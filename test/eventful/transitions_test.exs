defmodule Eventful.TransitionsTest do
  @moduledoc false

  use Eventful.DataCase

  alias Eventful.Test.{
    Model,
    Actor,
    User
  }

  setup do
    {:ok, model} =
      %Model{}
      |> Model.changeset(%{})
      |> Repo.insert()

    {:ok, actor} =
      %Actor{}
      |> Actor.changeset(%{name: "zack"})
      |> Repo.insert()

    {:ok, user} =
      %User{}
      |> User.changeset(%{name: "zack"})
      |> Repo.insert()

    {:ok, model: model, actor: actor, user: user}
  end

  describe "transition successfully" do
    test "can transition", %{model: model, actor: actor} do
      assert {:ok, transaction} =
               Eventful.Transit.perform(model, actor, "process")

      assert transaction.resource.current_state == "processing"
    end

    test "can transition using publishings", %{model: model, actor: actor} do
      assert {:ok, transaction} =
               Eventful.Transit.perform(model, actor, "publish",
                 domain: "publishings"
               )

      assert transaction.resource.publish_state == "published"
    end

    test "can transition internal", %{model: model, user: user} do
      assert {:ok, transaction} =
               Model.InternalEvent.handle(model, user, %{
                 domain: "internal_transitions",
                 name: "activate"
               })

      assert transaction.resource.internal_state == "active"
    end

    test "can transition with trigger", %{model: model, actor: actor} do
      Model.Event.handle(model, actor, %{
        domain: "transitions",
        name: "process"
      })

      model = Repo.get(Model, model.id)

      assert {:ok, transaction} =
               Model.Event.handle(model, actor, %{
                 domain: "transitions",
                 name: "approve"
               })

      assert transaction.trigger == :something_got_triggered
    end

    test "correctly capture trigger errors", %{model: model, actor: actor} do
      Model.Event.handle(model, actor, %{
        domain: "transitions",
        name: "process"
      })

      model = Repo.get(Model, model.id)

      assert {:error, %{code: :trigger, message: :something_went_wrong}} =
               Model.Event.handle(model, actor, %{
                 domain: "transitions",
                 name: "reject"
               })
    end

    test "can access events from model", %{model: model, actor: actor} do
      Model.Event.handle(model, actor, %{
        domain: "transitions",
        name: "process"
      })

      model =
        Model
        |> Repo.get(model.id)
        |> Repo.preload([:events])

      assert Enum.count(model.events) == 1
    end

    test "can guard against changes", %{model: model, actor: actor} do
      Model.Event.handle(model, actor, %{
        domain: "transitions",
        name: "process"
      })

      model = Repo.get(Model, model.id)

      assert {:error, message} =
               Model.Event.handle(model, actor, %{
                 domain: "transitions",
                 name: "pause"
               })

      assert message == "Cannot becaused current state version is 1"
    end
  end

  describe "transition failure" do
    test "should not transition if event name is wrong", %{
      model: model,
      actor: actor
    } do
      assert {:error, %{code: :invalid_transition_event}} =
               Model.Event.handle(model, actor, %{
                 domain: "transitions",
                 name: "weird"
               })
    end
  end

  describe "transition with comment" do
    test "can transition with comment", %{model: model, actor: actor} do
      comment = "did something"

      assert {:ok, transaction} =
               Model.Event.handle(model, actor, %{
                 domain: "transitions",
                 name: "process",
                 comment: comment
               })

      assert transaction.event.metadata.comment == comment
    end

    test "can transition with nil comment", %{model: model, actor: actor} do
      assert {:ok, transaction} =
               Model.Event.handle(model, actor, %{
                 domain: "transitions",
                 name: "process",
                 comment: nil
               })

      refute transaction.event.metadata.comment
    end
  end

  describe "transition with parameters" do
    test "can transition with parameters", %{model: model, actor: actor} do
      assert {:ok, transaction} =
               Model.Event.handle(model, actor, %{
                 domain: "transitions",
                 name: "process",
                 comment: "something",
                 parameters: %{"foo" => "bar"}
               })

      assert transaction.event.metadata.parameters == %{"foo" => "bar"}
    end
  end

  describe "transition with lock" do
    test "failed because of stale entry", %{model: model, actor: actor} do
      assert {:ok, %{resource: transitioned_model}} =
               Model.Event.handle(model, actor, %{
                 domain: "transitions",
                 name: "process",
                 comment: nil
               })

      assert transitioned_model.current_state_version == 1

      assert {:error,
              %Eventful.Error{
                code: :resource,
                message: %Ecto.Changeset{} = changeset
              }} =
               Model.Event.handle(model, actor, %{
                 domain: "transitions",
                 name: "process",
                 comment: nil
               })

      assert {"is stale", [stale: true]} ==
               Keyword.get(changeset.errors, :current_state)
    end
  end

  describe "transition from a stale state" do
    test "without lock, a second event from the same loaded state is rejected",
         %{model: model, actor: actor} do
      assert {:ok, %{resource: published}} =
               Eventful.Transit.perform(model, actor, "publish",
                 domain: "publishings"
               )

      assert published.publish_state == "published"

      # `model` still has publish_state "draft" in memory.
      assert {:error,
              %Eventful.Error{
                code: :resource,
                message: %Ecto.Changeset{} = changeset
              }} =
               Eventful.Transit.perform(model, actor, "archive",
                 domain: "publishings"
               )

      assert {"is stale", [stale: true]} ==
               Keyword.get(changeset.errors, :publish_state)

      assert Repo.get(Model, model.id).publish_state == "published"
      assert event_names(model, "publishings") == ["publish"]
    end

    test "without lock, the same event cannot be applied twice",
         %{model: model, actor: actor} do
      assert {:ok, _} =
               Eventful.Transit.perform(model, actor, "publish",
                 domain: "publishings"
               )

      assert {:error, %Eventful.Error{code: :resource}} =
               Eventful.Transit.perform(model, actor, "publish",
                 domain: "publishings"
               )

      assert event_names(model, "publishings") == ["publish"]
    end

    test "without lock, concurrent transitions commit exactly once",
         %{model: model, actor: actor} do
      results =
        ["publish", "archive"]
        |> Enum.map(fn event_name ->
          Task.async(fn ->
            Eventful.Transit.perform(model, actor, event_name,
              domain: "publishings"
            )
          end)
        end)
        |> Task.await_many()

      assert [{:ok, %{resource: winner}}] =
               Enum.filter(results, &match?({:ok, _}, &1))

      assert [{:error, %Eventful.Error{code: :resource}}] =
               Enum.filter(results, &match?({:error, _}, &1))

      assert Repo.get(Model, model.id).publish_state == winner.publish_state
      assert length(event_names(model, "publishings")) == 1
    end

    test "with lock, concurrent transitions commit exactly once",
         %{model: model, actor: actor} do
      results =
        [1, 2]
        |> Enum.map(fn _ ->
          Task.async(fn ->
            Eventful.Transit.perform(model, actor, "process")
          end)
        end)
        |> Task.await_many()

      assert [{:ok, _}] = Enum.filter(results, &match?({:ok, _}, &1))

      assert [{:error, %Eventful.Error{code: :resource}}] =
               Enum.filter(results, &match?({:error, _}, &1))

      reloaded = Repo.get(Model, model.id)
      assert reloaded.current_state == "processing"
      assert reloaded.current_state_version == 1
      assert event_names(model, "transitions") == ["process"]
    end
  end

  describe "transitions" do
    test "get all transitions", %{model: _model} do
      assert Enum.count(Model.Transitions.all()) == 4
    end
  end

  describe "valid states" do
    test "list unique valid states", %{model: _model} do
      assert Enum.sort(Model.Transitions.valid_states()) == [
               "approved",
               "created",
               "paused",
               "processing",
               "rejected"
             ]
    end
  end

  describe "show possible events" do
    test "show all possible events for a given model", %{model: model} do
      assert Model.Transitions.possible_events(model) == [
               %{from: "created", to: "processing", via: "process"}
             ]
    end
  end

  defp event_names(model, domain) do
    Model.Event
    |> where([e], e.model_id == ^model.id and e.domain == ^domain)
    |> select([e], e.name)
    |> Repo.all()
  end
end
