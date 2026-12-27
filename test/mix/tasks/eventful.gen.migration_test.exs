defmodule Mix.Tasks.Eventful.Gen.MigrationTest do
  use ExUnit.Case, async: false

  alias Mix.Tasks.Eventful.Gen.Migration

  setup do
    path =
      Path.join(
        System.tmp_dir!(),
        "eventful_gen_migration_#{System.unique_integer([:positive])}"
      )

    editor = System.get_env("ECTO_EDITOR")

    System.delete_env("ECTO_EDITOR")
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      File.rm_rf!(path)
      if editor, do: System.put_env("ECTO_EDITOR", editor)
      Mix.shell(Mix.Shell.IO)
    end)

    %{path: path}
  end

  defp generate(schema, path, extra \\ []) do
    [file] =
      Migration.run([schema, "--migrations-path", path, "--no-compile" | extra])

    file
  end

  test "generates the events table migration for the default table name", %{
    path: path
  } do
    file = generate("Eventful.Test.Model.Event", path)

    assert Path.dirname(file) == path
    assert Path.basename(file) =~ ~r/^\d{14}_create_model_events\.exs$/

    assert File.read!(file) == """
           defmodule Eventful.Test.Repo.Migrations.CreateModelEvents do
             use Ecto.Migration

             def change do
               create table(:model_events, primary_key: false) do
                 add(:id, :bigserial, primary_key: true)
                 add(:name, :string, null: false)
                 add(:domain, :string, null: false)
                 add(:metadata, :map, default: "{}")

                 add(:model_id, references(:models, on_delete: :restrict, type: :bigserial), null: false)
                 add(:actor_id, references(:actors, on_delete: :restrict, type: :bigserial), null: false)

                 timestamps(type: :utc_datetime_usec)
               end

               create(index(:model_events, [:model_id]))
               create(index(:model_events, [:actor_id]))
             end
           end
           """
  end

  test "uses the table_name option and the actor relation", %{path: path} do
    file = generate("Eventful.Test.Model.InternalEvent", path)
    contents = File.read!(file)

    assert Path.basename(file) =~ ~r/^\d{14}_create_model_internal_events\.exs$/

    assert contents =~
             "defmodule Eventful.Test.Repo.Migrations.CreateModelInternalEvents do"

    assert contents =~
             "create table(:model_internal_events, primary_key: false) do"

    assert contents =~
             "add(:user_id, references(:users, on_delete: :restrict, type: :bigserial), null: false)"

    assert contents =~ "create(index(:model_internal_events, [:user_id]))"
  end

  test "uses binary ids for the primary key and the foreign keys", %{path: path} do
    contents =
      "Eventful.Test.Model.UuidEvent"
      |> generate(path)
      |> File.read!()

    assert contents =~ "create table(:model_uuid_events, primary_key: false) do"
    assert contents =~ "add(:id, :binary_id, primary_key: true)"

    assert contents =~
             "add(:model_id, references(:models, on_delete: :restrict, type: :binary_id), null: false)"

    assert contents =~
             "add(:actor_id, references(:actors, on_delete: :restrict, type: :binary_id), null: false)"
  end

  test "the generated migration is valid Elixir that defines an Ecto migration",
       %{path: path} do
    file = generate("Eventful.Test.Model.UuidEvent", path)

    assert [{module, _binary}] = Code.compile_file(file)
    assert module == Eventful.Test.Repo.Migrations.CreateModelUuidEvents
    assert function_exported?(module, :__migration__, 0)
    assert function_exported?(module, :change, 0)
  end

  test "accepts the repo option", %{path: path} do
    file =
      generate("Eventful.Test.Model.Event", path, ["-r", "Eventful.Test.Repo"])

    assert File.read!(file) =~
             "defmodule Eventful.Test.Repo.Migrations.CreateModelEvents do"
  end

  test "refuses to create a second migration for the same table", %{path: path} do
    generate("Eventful.Test.Model.Event", path)

    assert_raise Mix.Error,
                 ~r/already a migration file with name create_model_events/,
                 fn ->
                   generate("Eventful.Test.Model.Event", path)
                 end
  end

  test "rejects a module that does not use Eventful", %{path: path} do
    assert_raise Mix.Error,
                 ~r/Eventful.Test.Model is not an Eventful schema/,
                 fn ->
                   generate("Eventful.Test.Model", path)
                 end

    refute File.exists?(path)
  end

  test "rejects a module that has a recorder instead of an events table",
       %{path: path} do
    assert_raise Mix.Error,
                 ~r/Eventful.Test.Document.Event has no events table .* Eventful.Test.Journal/,
                 fn ->
                   generate("Eventful.Test.Document.Event", path)
                 end

    refute File.exists?(path)
  end

  test "rejects a module that does not exist", %{path: path} do
    assert_raise Mix.Error, ~r/could not load Eventful.Test.Missing/, fn ->
      generate("Eventful.Test.Missing", path)
    end
  end

  test "requires exactly one schema module" do
    assert_raise Mix.Error,
                 ~r/expected eventful.gen.migration to receive an Eventful schema/,
                 fn ->
                   Migration.run([])
                 end

    assert_raise Mix.Error,
                 ~r/expected eventful.gen.migration to receive an Eventful schema/,
                 fn ->
                   Migration.run([
                     "Eventful.Test.Model.Event",
                     "Eventful.Test.Model.InternalEvent"
                   ])
                 end
  end
end

defmodule Mix.Tasks.Eventful.Gen.MigrationDatabaseTest do
  use Eventful.DataCase, async: false

  alias Eventful.Test.{Actor, Model, Repo}
  alias Eventful.Test.Model.GeneratedEvent
  alias Mix.Tasks.Eventful.Gen.Migration

  setup do
    path =
      Path.join(
        System.tmp_dir!(),
        "eventful_gen_migration_#{System.unique_integer([:positive])}"
      )

    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      File.rm_rf!(path)
      Mix.shell(Mix.Shell.IO)
    end)

    %{path: path}
  end

  defp generate_and_migrate(path) do
    [file] =
      Migration.run([
        "Eventful.Test.Model.GeneratedEvent",
        "--migrations-path",
        path,
        "--no-compile"
      ])

    [{migration, _binary}] = Code.compile_file(file)
    version = file |> Path.basename() |> Integer.parse() |> elem(0)

    result =
      Ecto.Migrator.up(Repo, version, migration,
        log: false,
        migration_lock: false
      )

    # Both database tests compile this module: unload it so neither
    # redefines it.
    :code.purge(migration)
    :code.delete(migration)

    result
  end

  test "the generated migration creates a table the event schema can use",
       %{path: path} do
    assert :ok = generate_and_migrate(path)

    model = Repo.insert!(%Model{})
    actor = Repo.insert!(%Actor{name: "zack"})

    event =
      Repo.insert!(%GeneratedEvent{
        model: model,
        actor: actor,
        name: "publish",
        domain: "transitions",
        metadata: %Eventful.Metadata{}
      })

    reloaded = Repo.get!(GeneratedEvent, event.id)

    assert reloaded.model_id == model.id
    assert reloaded.actor_id == actor.id
    assert reloaded.name == "publish"
    assert reloaded.domain == "transitions"
    # the column keeps the microseconds the schema writes
    assert reloaded.inserted_at == event.inserted_at
  end

  test "the repo's migration key defaults don't change the generated key types",
       %{path: path} do
    config = Application.get_env(:eventful, Repo)

    Application.put_env(
      :eventful,
      Repo,
      config ++
        [
          migration_primary_key: [type: :binary_id],
          migration_foreign_key: [type: :binary_id]
        ]
    )

    on_exit(fn -> Application.put_env(:eventful, Repo, config) end)

    assert :ok = generate_and_migrate(path)

    model = Repo.insert!(%Model{})
    actor = Repo.insert!(%Actor{name: "zack"})

    event =
      Repo.insert!(%GeneratedEvent{
        model: model,
        actor: actor,
        name: "publish",
        domain: "transitions",
        metadata: %Eventful.Metadata{}
      })

    assert is_integer(event.id)
    assert Repo.get!(GeneratedEvent, event.id).model_id == model.id
  end
end
