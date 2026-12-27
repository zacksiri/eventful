defmodule Eventful.MixProject do
  @moduledoc false
  use Mix.Project

  @version "3.5.0"

  def project do
    [
      app: :eventful,
      version: @version,
      elixir: "~> 1.8",
      elixirc_paths: elixirc_paths(Mix.env()),
      build_path: build_path(),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      package: package(),
      deps: deps(),
      test_coverage: [tool: ExCoveralls],
      docs: docs()
    ]
  end

  def cli do
    [
      preferred_envs: [
        coveralls: :test,
        "coveralls.detail": :test,
        "coveralls.post": :test,
        "coveralls.html": :test
      ]
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger]
    ]
  end

  defp package do
    [
      description: "Provide Event tracking for your Ecto Model",
      files: ["lib", "mix.exs", "README.md"],
      maintainers: ["Zack Siri"],
      licenses: ["MIT"],
      links: %{github: "https://github.com/zacksiri/eventful"}
    ]
  end

  # The test repo's adapter is chosen at compile time from EVENTFUL_ADAPTER
  # (see config/test.exs), so SQLite builds go to their own directory and
  # switching adapters never reuses a build made for the other one.
  defp build_path do
    case System.get_env("EVENTFUL_ADAPTER") do
      "sqlite" -> "_build/sqlite"
      _ -> "_build"
    end
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp aliases do
    [test: ["ecto.create --quiet", "ecto.migrate", "test"]]
  end

  defp docs do
    [
      source_ref: "#{@version}",
      main: "getting-started",
      extra_section: "GUIDES",
      extras: extras(),
      groups_for_extras: groups_for_extras()
    ]
  end

  defp extras do
    [
      "guides/introduction/getting-started.md",
      "guides/introduction/triggers.md",
      "guides/introduction/guards.md",
      "guides/introduction/transactions.md",
      "guides/introduction/recorders.md"
    ]
  end

  defp groups_for_extras do
    [
      Introduction: ~r/guides\/introduction\/.?/
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:ecto, "~> 3.0"},
      {:ecto_sql, "~> 3.4"},
      {:jason, "~> 1.0"},
      {:postgrex, "~> 0.14", only: :test},
      {:ecto_sqlite3, "~> 0.27", only: :test},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.27", only: :dev, runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false}
    ]
  end
end
