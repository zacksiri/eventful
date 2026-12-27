defmodule Eventful.Error do
  @moduledoc """
  The error returned when an event cannot be handled.
  """

  @enforce_keys [:code]
  defstruct [:code, :message, :data]

  @type t :: %__MODULE__{
          code: atom,
          message: any,
          data: map | String.t()
        }
end
