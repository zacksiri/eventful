defmodule Eventful.Record do
  @moduledoc """
  A transition as it is given to an `Eventful.Recorder`.

  It's plain data: there is no table behind it, and Eventful neither casts nor
  stores any of it.

    * `:name` - the name of the event, such as `"publish"`
    * `:domain` - the domain the event was handled in, such as `"transitions"`
    * `:field` - the governed field, such as `:current_state`
    * `:from` and `:to` - the state before and after the transition
    * `:resource` - the record before the transition
    * `:changes` - the changed attributes, in the same form as in the metadata
      of an event: `%{current_state: %{from: "draft", to: "published"}}`. It's
      empty for a transition to the same state, which changes nothing here
    * `:actor` - whatever the caller passed as the actor, which can be `nil`
    * `:comment` - the comment the caller passed, if any
    * `:parameters` - the parameters the caller passed, if any. They can be any
      term
  """

  @enforce_keys [:name, :domain, :field, :from, :to, :resource]
  defstruct [
    :name,
    :domain,
    :field,
    :from,
    :to,
    :resource,
    :actor,
    :comment,
    :parameters,
    changes: %{}
  ]

  @type t :: %__MODULE__{
          name: String.t(),
          domain: String.t(),
          field: atom,
          from: any,
          to: any,
          resource: struct,
          changes: %{optional(atom) => %{from: any, to: any}},
          actor: any,
          comment: String.t() | nil,
          parameters: any
        }
end
