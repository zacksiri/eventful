defmodule Eventful.Handler do
  @moduledoc """
  Behaviour for modules that handle an event, such as transitions and triggers.
  """

  @callback call(struct, struct, map) :: {:ok | :error, any}
end
