defmodule Eventful.Test.Repo do
  @moduledoc false

  # Postgres or SQLite, from EVENTFUL_ADAPTER (see config/test.exs).
  use Ecto.Repo,
    otp_app: :eventful,
    adapter: Application.compile_env!(:eventful, :test_adapter)
end
