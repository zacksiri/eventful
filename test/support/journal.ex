defmodule Eventful.Test.Journal do
  @moduledoc false

  # Stands in for an application's own journal. It runs in the process that
  # performs the transition, so tests can see every call in their mailbox.
  @behaviour Eventful.Recorder

  alias Eventful.Test.Journal.Entry

  @impl true
  def record(repo, %Eventful.Record{} = record, %{resource: resource} = steps) do
    send(self(), {:recorded, repo, record, steps})

    entry =
      repo.insert!(%Entry{
        kind: record.name,
        subject_id: resource.id,
        subject_version: resource.current_state_version
      })

    case record.parameters do
      {:fail, reason} -> {:error, reason}
      {:return, value} -> {:ok, value}
      _ -> {:ok, entry}
    end
  end
end
