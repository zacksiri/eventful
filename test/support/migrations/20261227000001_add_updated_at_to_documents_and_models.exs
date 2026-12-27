defmodule Eventful.Test.Repo.Migrations.AddUpdatedAtToDocumentsAndModels do
  use Ecto.Migration

  def change do
    alter table(:documents) do
      add(:updated_at, :utc_datetime_usec)
    end

    alter table(:models) do
      add(:updated_at, :utc_datetime_usec)
    end
  end
end
