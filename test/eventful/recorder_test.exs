defmodule Eventful.RecorderTest do
  @moduledoc false

  use Eventful.DataCase

  alias Ecto.Multi

  alias Eventful.Test.{
    Document,
    Journal
  }

  alias Eventful.Test.Journal.Entry

  defmodule Memo do
    @moduledoc false
    use Eventful.Transitable
    use Ecto.Schema
    import Ecto.Changeset

    __MODULE__.Transitions
    |> governs(:current_state, on: __MODULE__.Event)

    schema "documents" do
      field(:current_state, :string, default: "draft")
    end
  end

  defmodule PartialJournal do
    @moduledoc false
    @behaviour Eventful.Recorder

    # Requires an actor for "submit", and has no clause for "publish".
    @impl true
    def record(_repo, %Eventful.Record{name: "submit", actor: nil}, _steps),
      do: {:error, :actor_required}

    def record(repo, %Eventful.Record{name: "submit"}, %{resource: memo}) do
      repo.insert(%Entry{
        kind: "submit",
        subject_id: memo.id,
        subject_version: 0
      })
    end
  end

  defmodule Memo.Event do
    @moduledoc false
    use Eventful, recorder: Eventful.RecorderTest.PartialJournal

    handle(:transitions, using: Eventful.RecorderTest.Memo.Transitions)
  end

  defmodule Memo.Transitions do
    @moduledoc false
    use Eventful.Transition, repo: Eventful.Test.Repo

    Eventful.RecorderTest.Memo
    |> transition(
      [from: "draft", to: "published", via: "publish"],
      fn changes -> transit(changes) end
    )

    Eventful.RecorderTest.Memo
    |> transition(
      [from: "draft", to: "submitted", via: "submit"],
      fn changes -> transit(changes) end
    )
  end

  setup do
    {:ok, document: Repo.insert!(%Document{title: "hello"})}
  end

  describe "perform/4 with a recorder" do
    test "records the transition without an events table",
         %{document: document} do
      assert {:ok, %Eventful.Transition{} = transition} =
               Eventful.Transit.perform(document, "zack", "publish")

      assert %Entry{kind: "publish", subject_version: 1} = transition.event
      assert transition.resource.current_state == "published"
      assert transition.trigger == nil

      assert reload(document).current_state == "published"
      assert entries(document) == ["publish"]

      refute function_exported?(Document.Event, :__schema__, 1)
    end

    test "gives the recorder the transition and the updated record",
         %{document: document} do
      actor = {:agent, "a-1"}
      parameters = {:any, [term: self()]}

      assert {:ok, %{resource: updated}} =
               Eventful.Transit.perform(document, actor, "publish",
                 comment: "ready",
                 parameters: parameters
               )

      assert_received {:recorded, Repo, record, steps}

      assert record == %Eventful.Record{
               name: "publish",
               domain: "transitions",
               field: :current_state,
               from: "draft",
               to: "published",
               resource: document,
               changes: %{current_state: %{from: "draft", to: "published"}},
               actor: actor,
               comment: "ready",
               parameters: parameters
             }

      assert steps == %{resource: updated}
      assert updated.current_state_version == 1
    end

    test "accepts any term as the actor", %{document: document} do
      for actor <- ["zack", :system, nil, %{"id" => 1}] do
        document = Repo.insert!(%{document | id: nil})

        assert {:ok, _} = Eventful.Transit.perform(document, actor, "publish")
        assert_received {:recorded, _, %{actor: ^actor}, _}
      end
    end

    test "leaves out the comment and parameters that were not given",
         %{document: document} do
      assert {:ok, _} =
               Document.Event.handle(document, :system, %{
                 domain: "transitions",
                 name: "publish"
               })

      assert_received {:recorded, _, %{comment: nil, parameters: nil}, _}
    end

    test "uses the governor of the domain", %{document: document} do
      assert {:ok, %{resource: %{visibility: "public"}}} =
               Eventful.Transit.perform(document, :system, "share",
                 domain: "visibilities"
               )

      assert_received {:recorded, _,
                       %{
                         field: :visibility,
                         domain: "visibilities",
                         from: "private",
                         to: "public"
                       }, _}
    end

    test "rolls back the state change if the recorder fails",
         %{document: document} do
      assert {:error, %Eventful.Error{code: :event, message: {:journal, 507}}} =
               Eventful.Transit.perform(document, "zack", "publish",
                 parameters: {:fail, {:journal, 507}}
               )

      assert_received {:recorded, _, _, _}
      assert reload(document) == document
      assert entries(document) == []
    end

    test "never calls the recorder for a stale transition",
         %{document: document} do
      assert {:ok, _} = Eventful.Transit.perform(document, "zack", "publish")
      assert_received {:recorded, _, _, _}

      assert_stale(:current_state, fn ->
        Eventful.Transit.perform(document, "zack", "publish")
      end)

      refute_received {:recorded, _, _, _}
      assert entries(document) == ["publish"]
    end

    test "never calls the recorder if a guard or the graph refuses",
         %{document: document} do
      untitled = Repo.insert!(%Document{title: "untitled"})

      assert {:error, "needs a title"} =
               Eventful.Transit.perform(untitled, "zack", "publish")

      assert {:error, %Eventful.Error{code: :invalid_transition_event}} =
               Eventful.Transit.perform(document, "zack", "archive")

      refute_received {:recorded, _, _, _}
    end

    test "concurrent transitions record exactly one entry",
         %{document: document} do
      for event_name <- ["publish", "revise"] do
        document = Repo.insert!(%{document | id: nil})

        results =
          [1, 2]
          |> Enum.map(fn _ ->
            Task.async(fn ->
              Eventful.Transit.perform(document, "zack", event_name)
            end)
          end)
          |> Task.await_many()

        assert [{:ok, _}] = Enum.filter(results, &match?({:ok, _}, &1))

        assert [{:error, %Eventful.Error{code: :resource}}] =
                 Enum.filter(results, &match?({:error, _}, &1))

        assert reload(document).current_state_version == 1
        assert entries(document) == [event_name]
      end
    end
  end

  test "a recorder that requires an actor rolls back a transition without one" do
    memo = Repo.insert!(%Memo{})
    params = %{domain: "transitions", name: "submit"}

    assert {:error, %Eventful.Error{code: :event, message: :actor_required}} =
             Memo.Event.handle(memo, nil, params)

    assert Repo.get!(Memo, memo.id).current_state == "draft"
    assert entries(memo) == []

    assert {:ok, _} = Memo.Event.handle(memo, %{id: 1}, params)
    assert Repo.get!(Memo, memo.id).current_state == "submitted"
    assert entries(memo) == ["submit"]
  end

  describe "a recorder without a matching clause" do
    setup do
      {:ok,
       memo: Repo.insert!(%Memo{}),
       params: %{domain: "transitions", name: "publish"}}
    end

    test "is reported as an invalid event and rolls back the state change",
         %{memo: memo, params: params} do
      assert {:error, %Eventful.Error{code: :invalid_transition_event}} =
               Memo.Event.handle(memo, "zack", params)

      assert Repo.get!(Memo, memo.id).current_state == "draft"
      assert entries(memo) == []
    end

    # The event is valid, so the error above comes from the recorder.
    test "raises when the Multi from multi/3 runs",
         %{memo: memo, params: params} do
      assert {:ok, multi} = Memo.Event.multi(memo, "zack", params)

      assert_raise FunctionClauseError, ~r/PartialJournal.record\/3/, fn ->
        Repo.transaction(multi)
      end

      assert Repo.get!(Memo, memo.id).current_state == "draft"
    end
  end

  describe "a transition to the same state with a recorder" do
    test "changes an autogenerated updated_at" do
      updated_at = ~U[2020-01-01 00:00:00.000000Z]
      document = Repo.insert!(%Document{updated_at: updated_at})

      assert {:ok, %{resource: revised}} =
               Eventful.Transit.perform(document, "zack", "revise")

      assert DateTime.compare(revised.updated_at, updated_at) == :gt
      assert reload(document).updated_at == revised.updated_at
    end

    test "raises the lock version", %{document: document} do
      assert {:ok, %{resource: revised}} =
               Eventful.Transit.perform(document, "zack", "revise")

      assert revised.current_state == "draft"
      assert revised.current_state_version == 1
      assert reload(document) == revised

      assert_received {:recorded, _, record, %{resource: ^revised}}
      assert %{from: "draft", to: "draft", resource: ^document} = record
      assert record.changes == %{}

      assert {:ok, %{resource: %{current_state_version: 2}}} =
               Eventful.Transit.perform(revised, "zack", "revise")

      assert entries(document) == ["revise", "revise"]
    end

    test "is stale if only the lock version moved", %{document: document} do
      assert {:ok, _} = Eventful.Transit.perform(document, "zack", "revise")
      assert_received {:recorded, _, _, _}

      assert_stale(:current_state, fn ->
        Eventful.Transit.perform(document, "zack", "revise")
      end)

      refute_received {:recorded, _, _, _}
      assert reload(document).current_state_version == 1
      assert entries(document) == ["revise"]
    end

    test "is stale without a lock if the state moved", %{document: document} do
      perform = &Eventful.Transit.perform(document, "zack", &1, domain: &2)

      assert {:ok, _} = perform.("confirm", "visibilities")
      assert {:ok, _} = perform.("share", "visibilities")
      assert_received {:recorded, _, %{name: "confirm"}, _}
      assert_received {:recorded, _, %{name: "share"}, _}

      assert_stale(:visibility, fn -> perform.("confirm", "visibilities") end)

      refute_received {:recorded, _, _, _}
      assert reload(document).visibility == "public"
      assert entries(document) == ["confirm", "share"]
    end
  end

  describe "triggers with a recorder" do
    setup %{document: document} do
      {:ok, %{resource: published}} =
        Eventful.Transit.perform(document, "zack", "publish")

      {:ok, document: published}
    end

    test "receive what the recorder returned", %{document: document} do
      assert {:ok, transition} =
               Eventful.Transit.perform(document, "zack", "archive")

      assert %Entry{kind: "archive"} = entry = transition.event

      assert transition.trigger == {:triggered, entry, transition.resource}
    end

    test "receive a result that is not a map", %{document: document} do
      assert {:ok, %{event: 42, trigger: {:triggered, 42, _}}} =
               Eventful.Transit.perform(document, "zack", "archive",
                 parameters: {:return, 42}
               )
    end

    test "roll back the recorded entry if they fail", %{document: document} do
      assert {:error, %Eventful.Error{code: :trigger, message: :trigger_failed}} =
               Eventful.Transit.perform(document, "zack", "remove")

      assert_received {:recorded, _, %{name: "remove"}, _}
      assert reload(document) == document
      assert entries(document) == ["publish"]
    end
  end

  describe "multi/3 with a recorder" do
    test "runs the recorder as the event step, after the resource step",
         %{document: document} do
      assert {:ok, %Multi{} = multi} =
               Document.Event.multi(document, "zack", %{
                 domain: "transitions",
                 name: "publish"
               })

      assert Keyword.keys(Multi.to_list(multi)) == [:resource, :event]
      refute_received {:recorded, _, _, _}
      assert reload(document).current_state == "draft"

      assert {:ok, %{event: %Entry{kind: "publish"}, resource: resource}} =
               Repo.transaction(multi)

      assert resource.current_state == "published"
      assert entries(document) == ["publish"]
    end

    test "includes the trigger step", %{document: document} do
      {:ok, %{resource: published}} =
        Eventful.Transit.perform(document, "zack", "publish")

      {:ok, multi} =
        Document.Event.multi(published, "zack", %{
          domain: "transitions",
          name: "archive"
        })

      assert Keyword.keys(Multi.to_list(multi)) == [:resource, :event, :trigger]

      assert {:ok, %{event: entry, trigger: {:triggered, entry, _}}} =
               Repo.transaction(multi)
    end

    test "rolls back the state change if the recorder fails",
         %{document: document} do
      {:ok, multi} =
        Document.Event.multi(document, "zack", %{
          domain: "transitions",
          name: "publish",
          parameters: {:fail, :journal_down}
        })

      assert {:error, :event, :journal_down, %{resource: _}} =
               Repo.transaction(multi)

      assert reload(document) == document
      assert entries(document) == []
    end

    test "never calls the recorder if the record moved after building",
         %{document: document} do
      for event_name <- ["publish", "revise"] do
        document = Repo.insert!(%{document | id: nil})

        {:ok, multi} =
          Document.Event.multi(document, "zack", %{
            domain: "transitions",
            name: event_name
          })

        assert {:ok, _} = Eventful.Transit.perform(document, "zack", "revise")
        assert_received {:recorded, _, _, _}

        assert {:error, :resource, changeset, _} = Repo.transaction(multi)
        assert {"is stale", [stale: true]} = changeset.errors[:current_state]

        refute_received {:recorded, _, _, _}
        assert entries(document) == ["revise"]
      end
    end
  end

  describe "an outer transaction" do
    setup do
      {:ok, other: Repo.insert!(%Document{title: "other"})}
    end

    test "commits transitions of different records together",
         %{document: document, other: other} do
      assert {:ok, :done} =
               Repo.transaction(fn ->
                 {:ok, _} = Eventful.Transit.perform(document, "a", "publish")
                 {:ok, _} = Eventful.Transit.perform(other, "a", "revise")
                 :done
               end)

      assert reload(document).current_state == "published"
      assert reload(other).current_state_version == 1
      assert entries(document) == ["publish"]
      assert entries(other) == ["revise"]
    end

    test "rolls back both if the recorder fails for the second",
         %{document: document, other: other} do
      assert {:error, %Eventful.Error{code: :event, message: :journal_down}} =
               Repo.transaction(fn ->
                 {:ok, _} = Eventful.Transit.perform(document, "a", "publish")

                 {:error, error} =
                   Eventful.Transit.perform(other, "a", "publish",
                     parameters: {:fail, :journal_down}
                   )

                 Repo.rollback(error)
               end)

      assert_untouched([document, other])
    end

    test "rolls back both if the second is stale, also if the caller goes on",
         %{document: document, other: other} do
      {:ok, _} = Eventful.Transit.perform(other, "a", "revise")

      assert {:error, :rollback} =
               Repo.transaction(fn ->
                 {:ok, _} = Eventful.Transit.perform(document, "a", "publish")

                 {:error, %Eventful.Error{code: :resource}} =
                   Eventful.Transit.perform(other, "a", "publish")

                 :ignored
               end)

      assert_untouched([document])
      assert reload(other).current_state == "draft"
      assert entries(other) == ["revise"]
    end
  end

  describe "use Eventful with :recorder" do
    test "refuses a table name" do
      assert_raise CompileError,
                   ~r/either :recorder or :table_name, not both/,
                   fn ->
                     Code.eval_string("""
                     defmodule Eventful.RecorderTest.BothOptions do
                       use Eventful,
                         recorder: Eventful.Test.Journal,
                         table_name: "document_events"
                     end
                     """)
                   end
    end

    test "refers to the recorder at runtime only" do
      tracers = Code.get_compiler_option(:tracers)
      Code.put_compiler_option(:tracers, [__MODULE__.Tracer | tracers])
      on_exit(fn -> Code.put_compiler_option(:tracers, tracers) end)

      Code.compile_string("""
      defmodule Eventful.RecorderTest.RuntimeReference do
        use Eventful, recorder: Eventful.Test.Journal
      end
      """)

      assert_received {:reference, Journal, function} when function != nil
      refute_received {:reference, Journal, nil}
    end
  end

  defmodule Tracer do
    @moduledoc false

    # A reference made outside a function is a compile-time dependency.
    def trace({:alias_reference, _meta, module}, env) do
      send(self(), {:reference, module, env.function})
      :ok
    end

    def trace(_event, _env), do: :ok
  end

  defp assert_stale(field, fun) do
    assert {:error,
            %Eventful.Error{
              code: :resource,
              message: %Ecto.Changeset{errors: errors}
            }} = fun.()

    assert errors[field] == {"is stale", [stale: true]}
  end

  defp assert_untouched(documents) do
    for document <- documents do
      assert reload(document) == document
      assert entries(document) == []
    end
  end

  defp reload(document), do: Repo.get!(Document, document.id)

  defp entries(document) do
    Entry
    |> where([e], e.subject_id == ^document.id)
    |> order_by([e], e.id)
    |> select([e], e.kind)
    |> Repo.all()
  end
end
