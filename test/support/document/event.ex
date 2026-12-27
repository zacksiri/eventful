defmodule Eventful.Test.Document.Event do
  @moduledoc false

  alias Eventful.Test.{
    Document,
    Journal
  }

  use Eventful, recorder: Journal

  handle(:transitions, using: Document.Transitions)
  handle(:visibilities, using: Document.Visibilities)
end

defimpl Eventful.Transit, for: Eventful.Test.Document do
  alias Eventful.Test.Document.Event

  def perform(document, actor, event_name, options \\ []) do
    Event.handle(document, actor, %{
      domain: Keyword.get(options, :domain, "transitions"),
      name: event_name,
      comment: Keyword.get(options, :comment),
      parameters: Keyword.get(options, :parameters)
    })
  end
end
