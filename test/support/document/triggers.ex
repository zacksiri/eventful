defmodule Eventful.Test.Document.Triggers do
  @moduledoc false

  use Eventful.Trigger

  alias Eventful.Test.Document

  Document
  |> trigger([currently: "archived"], fn event, document ->
    {:ok, {:triggered, event, document}}
  end)

  Document
  |> trigger([currently: "removed"], fn _event, _document ->
    {:error, :trigger_failed}
  end)
end
