defmodule Mix.Tasks.Eventful.Gen.Migration do
  @shortdoc "Generates the events table migration for an Eventful schema"

  @moduledoc """
  Generates the migration that creates the events table for an Eventful
  event schema.

      $ mix eventful.gen.migration MyApp.Post.UserEvent
      $ mix eventful.gen.migration MyApp.Post.UserEvent -r MyApp.Repo

  The table name, the parent and actor foreign keys, the tables they
  reference and the primary key type are read from the compiled schema,
  so the migration always matches the `use Eventful` options. The file is
  written by `mix ecto.gen.migration`, which picks the repo, the migrations
  directory and the timestamp.

  An event module with a `:recorder` has no events table, so the task refuses it.

  The primary and foreign key types are always written out (`:bigserial`
  for integer ids), so the repo's `:migration_primary_key` and
  `:migration_foreign_key` settings don't change them.

  ## Command line options

    * `-r`, `--repo` - the repo to generate the migration for
    * `--migrations-path` - the directory to write the migration to
    * `--no-compile` - does not compile the application before running
    * `--no-deps-check` - does not check dependencies before running
  """

  use Mix.Task

  alias Mix.Tasks.Ecto.Gen.Migration, as: EctoGenMigration

  @switches [
    repo: [:string, :keep],
    migrations_path: :string,
    no_compile: :boolean,
    no_deps_check: :boolean
  ]

  @aliases [r: :repo]

  @impl true
  def run(args) do
    {opts, positional} =
      OptionParser.parse!(args, strict: @switches, aliases: @aliases)

    schema =
      case positional do
        [schema] ->
          schema

        _ ->
          Mix.raise(
            "expected eventful.gen.migration to receive an Eventful schema module, " <>
              "got: #{inspect(Enum.join(args, " "))}"
          )
      end

    unless opts[:no_compile], do: Mix.Task.run("compile", args)

    module = load_eventful_schema!(schema)
    table = module.__schema__(:source)

    EctoGenMigration.run(
      ["create_#{table}", "--change", change(module)] ++
        List.delete(args, schema)
    )
  end

  defp load_eventful_schema!(schema) do
    module = Module.concat([schema])

    case Code.ensure_compiled(module) do
      {:module, module} ->
        cond do
          function_exported?(module, :__eventful__, 1) ->
            module

          function_exported?(module, :__eventful_recorder__, 0) ->
            Mix.raise(
              "#{inspect(module)} has no events table to generate a migration for, " <>
                "it records its transitions with #{inspect(module.__eventful_recorder__())}"
            )

          true ->
            Mix.raise(
              "#{inspect(module)} is not an Eventful schema, it does not `use Eventful`"
            )
        end

      {:error, _} ->
        Mix.raise(
          "could not load #{inspect(module)}, make sure the module name is correct"
        )
    end
  end

  defp change(module) do
    table = atom_literal(module.__schema__(:source))
    {parent, _} = module.__eventful__(:parent)
    {actor, _} = module.__eventful__(:actor)

    keys =
      Enum.map([parent, actor], &module.__schema__(:association, &1).owner_key)

    # Key types are always written out, so the repo's :migration_primary_key
    # and :migration_foreign_key config can't make them differ from the schema.
    id_type = inspect(migration_type(module.__schema__(:type, :id)))

    references =
      Enum.map_join([parent, actor], "\n", fn relation ->
        "      #{reference(module, relation)}"
      end)

    indexes =
      Enum.map_join(keys, "\n", fn key ->
        "    create(index(#{table}, [#{inspect(key)}]))"
      end)

    """
        create table(#{table}, primary_key: false) do
          add(:id, #{id_type}, primary_key: true)
          add(:name, :string, null: false)
          add(:domain, :string, null: false)
          add(:metadata, :map, default: "{}")

    #{references}

          timestamps(type: :utc_datetime_usec)
        end

    #{indexes}
    """
    |> String.trim_trailing()
  end

  defp reference(module, relation) do
    %{owner_key: key, related: related, related_key: related_key} =
      module.__schema__(:association, relation)

    options =
      [on_delete: :restrict]
      |> put_unless(:column, related_key, :id)
      |> Kernel.++(type: migration_type(module.__schema__(:type, key)))
      |> Enum.map_join(", ", fn {name, value} ->
        "#{name}: #{inspect(value)}"
      end)

    table = atom_literal(related.__schema__(:source))

    "add(#{inspect(key)}, references(#{table}, #{options}), null: false)"
  end

  # :id is Ecto's integer id; :bigserial is what a migration uses for it.
  defp migration_type(:id), do: :bigserial
  defp migration_type(type), do: Ecto.Type.type(type)

  defp put_unless(options, _name, default, default), do: options

  defp put_unless(options, name, value, _default),
    do: options ++ [{name, value}]

  defp atom_literal(name), do: inspect(String.to_atom(name))
end
