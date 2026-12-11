defmodule Eventful.Test.Model.ManualHandler do
  @moduledoc false

  # A hand-written handler that only implements the required call/3.
  @behaviour Eventful.Handler

  @impl true
  def call(_actor, resource, _params), do: {:ok, resource}
end
