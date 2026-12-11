import Config

# The suite runs against Postgres by default. Set EVENTFUL_ADAPTER=sqlite to
# run it against SQLite (ecto_sqlite3) instead; mix.exs gives each adapter its
# own build directory because the test repo's adapter is fixed at compile time.
case System.get_env("EVENTFUL_ADAPTER", "postgres") do
  "postgres" ->
    config :eventful, :test_adapter, Ecto.Adapters.Postgres

    config :eventful, Eventful.Test.Repo,
      database: System.get_env("POSTGRES_DB") || "eventful_test",
      hostname: System.get_env("POSTGRES_HOST") || "localhost",
      username: System.get_env("POSTGRES_USERNAME") || "postgres",
      password: System.get_env("POSTGRES_PASSWORD") || ""

  "sqlite" ->
    config :eventful, :test_adapter, Ecto.Adapters.SQLite3

    config :eventful, Eventful.Test.Repo,
      database: Path.expand("../_build/sqlite/eventful_test.db", __DIR__)

  other ->
    raise "EVENTFUL_ADAPTER must be postgres or sqlite, got: #{inspect(other)}"
end

config :eventful, Eventful.Test.Repo,
  pool: Ecto.Adapters.SQL.Sandbox,
  priv: "test/support/"

config :eventful,
  ecto_repos: [Eventful.Test.Repo]

config :logger, level: :warning
