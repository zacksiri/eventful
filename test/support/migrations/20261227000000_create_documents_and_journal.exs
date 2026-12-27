defmodule Eventful.Test.Repo.Migrations.CreateDocumentsAndJournal do
  use Ecto.Migration

  # There is no events table for documents: their transitions are recorded in
  # the application's own journal.
  def change do
    create table(:documents) do
      add(:title, :string)
      add(:current_state, :string, default: "draft", null: false)
      add(:current_state_version, :integer, default: 0, null: false)
      add(:visibility, :string, default: "private", null: false)
    end

    create table(:journal_entries) do
      add(:kind, :string, null: false)
      add(:subject_id, :integer, null: false)
      add(:subject_version, :integer, null: false)
    end
  end
end
