defmodule Eventful.Test.Document.Visibilities do
  @moduledoc false

  # Governed without a lock.
  alias Eventful.Test.Document

  @behaviour Eventful.Handler

  use Eventful.Transition,
    repo: Eventful.Test.Repo,
    eventful_state: :visibility

  Document
  |> transition(
    [from: "private", to: "private", via: "confirm"],
    fn changes -> transit(changes) end
  )

  Document
  |> transition(
    [from: "private", to: "public", via: "share"],
    fn changes -> transit(changes) end
  )
end
