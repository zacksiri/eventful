defmodule Eventful.Test.Document do
  @moduledoc false

  # Governed through a recorder: it has no events table.
  use Eventful.Transitable

  use Ecto.Schema

  import Ecto.Changeset

  alias __MODULE__.Event
  alias __MODULE__.Transitions
  alias __MODULE__.Visibilities

  Transitions
  |> governs(:current_state, on: Event, lock: :current_state_version)

  Visibilities
  |> governs(:visibility, on: Event)

  schema "documents" do
    field(:title, :string)

    field(:current_state, :string, default: "draft")
    field(:current_state_version, :integer, default: 0)

    field(:visibility, :string, default: "private")

    timestamps(inserted_at: false, type: :utc_datetime_usec)
  end
end
