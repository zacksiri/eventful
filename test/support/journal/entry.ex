defmodule Eventful.Test.Journal.Entry do
  @moduledoc false
  use Ecto.Schema

  schema "journal_entries" do
    field(:kind, :string)
    field(:subject_id, :integer)
    field(:subject_version, :integer)
  end
end
