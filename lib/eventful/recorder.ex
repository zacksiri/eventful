defmodule Eventful.Recorder do
  @moduledoc """
  Behaviour for modules that record transitions in place of an events table.

  An application that already keeps its own journal can make the journal entry
  the event. Name the recorder in the event module:

      defmodule MyApp.Post.Event do
        alias MyApp.Post

        use Eventful, recorder: MyApp.Journal

        handle(:transitions, using: Post.Transitions)
      end

  And append to the journal in the recorder:

      defmodule MyApp.Journal do
        @behaviour Eventful.Recorder

        alias MyApp.Journal.Entry

        @impl true
        def record(repo, %Eventful.Record{} = record, %{resource: post}) do
          repo.insert(%Entry{
            name: record.name,
            subject_id: post.id,
            from: record.from,
            to: record.to,
            actor: record.actor
          })
        end
      end

  See the [recorders guide](recorders.md) for when to use one.
  """

  alias Ecto.Changeset
  alias Eventful.Record

  @doc """
  Records a transition.

  It runs as the `:event` step of the transition's `Ecto.Multi`, after the
  `:resource` step and in the same transaction, so it's never called for a
  stale transition. It receives the repo, the transition and the results of the
  steps so far. `:resource` holds the updated record.

  The value in `{:ok, value}` becomes the event of the transition and is what
  triggers receive. `{:error, reason}` rolls everything back.

  Accept every transition of the event modules that name this recorder.
  `handle/3` reports a `FunctionClauseError` raised in a transition, also one
  from the recorder, as an `:invalid_transition_event` error.
  """
  @callback record(
              repo :: module,
              record :: Record.t(),
              changes :: %{required(:resource) => struct, optional(any) => any}
            ) :: {:ok, any} | {:error, any}

  # The functions below live here rather than in Eventful.Transition or
  # Eventful.Transitable because those are imported into the application's
  # modules, where a new function could clash with one of its own.

  @doc false
  # Pairs the resource changeset with what records the transition: the event
  # changeset, or an Eventful.Record if the event module has a recorder.
  def with_event(changeset, governor, to, actor, resource, params) do
    if recorder(governor.via) do
      record = %Record{
        name: params.name,
        domain: params.domain,
        field: governor.governs,
        from: Map.get(resource, governor.governs),
        to: to,
        resource: resource,
        changes: Eventful.Metadata.changes(resource, changeset.changes),
        actor: actor,
        comment: Map.get(params, :comment),
        parameters: Map.get(params, :parameters)
      }

      {ensure_checked(changeset, governor), record}
    else
      governor.via.with_metadata(changeset, actor, resource, params)
    end
  end

  @doc false
  # The recorder that the resource's event module names for these transitions.
  def fetch!(%Record{resource: %resource_module{}}, transitions) do
    %{via: via} =
      Enum.find(resource_module.governors(), &(&1.module == transitions))

    recorder(via)
  end

  defp recorder(event_module) do
    if Code.ensure_loaded?(event_module) and
         function_exported?(event_module, :__eventful_recorder__, 0),
       do: event_module.__eventful_recorder__()
  end

  # A transition to the same state has no changes, and Ecto skips an update
  # without changes. The previous state and the lock version would then go
  # unchecked, so write the state again with the checks state_changeset/2 adds
  # to every other transition.
  defp ensure_checked(changeset, %{governs: field, lock: lock}) do
    if Map.has_key?(changeset.changes, field) do
      changeset
    else
      state = Map.get(changeset.data, field)

      changeset
      |> Changeset.force_change(field, state)
      |> Map.update!(:filters, &Map.put(&1, field, state))
      |> maybe_lock(lock)
    end
  end

  defp maybe_lock(changeset, nil), do: changeset

  defp maybe_lock(changeset, lock),
    do: Changeset.optimistic_lock(changeset, lock)
end
