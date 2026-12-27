defmodule Eventful.Test.Document.Transitions do
  @moduledoc false

  alias Eventful.Test.Document

  @behaviour Eventful.Handler

  use Eventful.Transition, repo: Eventful.Test.Repo

  Document
  |> transition(
    [from: "draft", to: "draft", via: "revise"],
    fn changes -> transit(changes) end
  )

  Document
  |> transition(
    [from: "draft", to: "published", via: "publish"],
    fn {document_changeset, _record} = changes ->
      if document_changeset.data.title == "untitled",
        do: {:error, "needs a title"},
        else: transit(changes)
    end
  )

  Document
  |> transition(
    [from: "published", to: "archived", via: "archive"],
    fn changes -> transit(changes, Document.Triggers) end
  )

  Document
  |> transition(
    [from: "published", to: "removed", via: "remove"],
    fn changes -> transit(changes, Document.Triggers) end
  )
end
