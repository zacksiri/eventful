defmodule Eventful.DataCase do
  @moduledoc false

  use ExUnit.CaseTemplate

  alias Ecto.Adapters.SQL.Sandbox
  alias Eventful.Test.Repo

  using do
    quote do
      alias Eventful.Test.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import Eventful.DataCase
    end
  end

  setup tags do
    :ok = Sandbox.checkout(Repo)

    if !tags[:async] do
      Sandbox.mode(Repo, {:shared, self()})
    end

    :ok
  end
end
