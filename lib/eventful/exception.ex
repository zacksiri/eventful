defmodule Eventful.Exception do
  @moduledoc """
  Exceptions raised by Eventful.
  """

  defmodule UnexpectedReturnValue do
    @moduledoc """
    Raised when a handler returns something other than `{:ok, any()}` or
    `{:error, any()}`.
    """

    defexception message: "Expecting either {:ok, any()} or {:error, any()}"
  end
end
