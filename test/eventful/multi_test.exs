defmodule Eventful.MultiTest do
  @moduledoc false

  use Eventful.DataCase

  alias Ecto.Multi

  alias Eventful.Test.{
    Actor,
    Model
  }

  setup do
    model = Repo.insert!(%Model{})
    actor = Repo.insert!(%Actor{name: "zack"})

    {:ok, model: model, actor: actor}
  end

  describe "multi/3" do
    test "builds the transition without running it", %{
      model: model,
      actor: actor
    } do
      assert {:ok, %Multi{} = multi} =
               Model.Event.multi(model, actor, %{
                 domain: "transitions",
                 name: "process"
               })

      assert Keyword.keys(Multi.to_list(multi)) == [:event, :resource]
      assert Repo.get(Model, model.id).current_state == "created"
      assert event_names(model) == []

      assert {:ok, %{event: event, resource: resource}} =
               Repo.transaction(multi)

      assert event.name == "process"
      assert resource.current_state == "processing"
      assert Repo.get(Model, model.id).current_state == "processing"
      assert event_names(model) == ["process"]
    end

    test "commits with the caller's own steps", %{model: model, actor: actor} do
      {:ok, transition} =
        Model.Event.multi(model, actor, %{
          domain: "publishings",
          name: "publish"
        })

      journal =
        Multi.run(Multi.new(), :journal, fn _repo, %{event: event} ->
          {:ok, {:journaled, event.id}}
        end)

      assert {:ok, %{event: event, journal: {:journaled, event_id}}} =
               transition
               |> Multi.append(journal)
               |> Repo.transaction()

      assert event_id == event.id
      assert Repo.get(Model, model.id).publish_state == "published"
    end

    test "rolls back the transition when a caller's step fails",
         %{model: model, actor: actor} do
      {:ok, transition} =
        Model.Event.multi(model, actor, %{
          domain: "publishings",
          name: "publish"
        })

      failing =
        Multi.run(Multi.new(), :journal, fn _, _ -> {:error, :journal_down} end)

      assert {:error, :journal, :journal_down, %{event: _, resource: _}} =
               transition
               |> Multi.append(failing)
               |> Repo.transaction()

      assert Repo.get(Model, model.id).publish_state == "draft"
      assert event_names(model) == []
    end

    test "includes the trigger step", %{model: model, actor: actor} do
      {:ok, %{resource: model}} =
        Eventful.Transit.perform(model, actor, "process")

      assert {:ok, multi} =
               Model.Event.multi(model, actor, %{
                 domain: "transitions",
                 name: "approve"
               })

      assert Keyword.keys(Multi.to_list(multi)) == [:event, :resource, :trigger]

      assert {:ok, %{trigger: :something_got_triggered}} =
               Repo.transaction(multi)
    end

    test "runs guards when building", %{model: model, actor: actor} do
      {:ok, %{resource: model}} =
        Eventful.Transit.perform(model, actor, "process")

      assert {:error, "Cannot becaused current state version is 1"} =
               Model.Event.multi(model, actor, %{
                 domain: "transitions",
                 name: "pause"
               })
    end

    test "rejects an event that is not in the graph", %{
      model: model,
      actor: actor
    } do
      assert {:error, %Eventful.Error{code: :invalid_transition_event}} =
               Model.Event.multi(model, actor, %{
                 domain: "transitions",
                 name: "approve"
               })
    end

    test "is stale when the record moved after the Multi was built",
         %{model: model, actor: actor} do
      {:ok, multi} =
        Model.Event.multi(model, actor, %{
          domain: "publishings",
          name: "archive"
        })

      assert {:ok, _} =
               Eventful.Transit.perform(model, actor, "publish",
                 domain: "publishings"
               )

      assert {:error, :resource, %Ecto.Changeset{} = changeset, _} =
               Repo.transaction(multi)

      assert {"is stale", [stale: true]} ==
               Keyword.get(changeset.errors, :publish_state)

      assert Repo.get(Model, model.id).publish_state == "published"
      assert event_names(model) == ["publish"]
    end

    test "does not change how handle/3 runs afterwards",
         %{model: model, actor: actor} do
      {:ok, %Multi{}} =
        Model.Event.multi(model, actor, %{
          domain: "transitions",
          name: "process"
        })

      assert {:ok, %Eventful.Transition{resource: resource}} =
               Model.Event.handle(model, actor, %{
                 domain: "transitions",
                 name: "process"
               })

      assert resource.current_state == "processing"
    end

    test "is available on the transitions module", %{model: model, actor: actor} do
      assert {:ok, %Multi{}} =
               Model.Transitions.multi(actor, model, %{
                 domain: "transitions",
                 name: "process"
               })
    end

    test "reports a handler without multi/3", %{model: model, actor: actor} do
      assert {:ok, ^model} =
               Model.Event.handle(model, actor, %{domain: "manual", name: "any"})

      assert {:error, %Eventful.Error{code: :multi_not_supported}} =
               Model.Event.multi(model, actor, %{domain: "manual", name: "any"})
    end
  end

  defp event_names(model) do
    Model.Event
    |> where([e], e.model_id == ^model.id)
    |> select([e], e.name)
    |> Repo.all()
  end
end
