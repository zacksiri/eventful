defmodule Eventful.Handler do
  @moduledoc """
  Behaviour for modules that handle an event, such as transitions and triggers.
  """

  @callback call(struct, struct, map) :: {:ok | :error, any}

  @doc """
  Builds the transition as an `Ecto.Multi` without running it.

  Modules that `use Eventful.Transition` define it. It's optional, so handlers
  written by hand only need `call/3`.
  """
  @callback multi(struct, struct, map) ::
              {:ok, Ecto.Multi.t()} | {:error, any}

  @optional_callbacks multi: 3
end
