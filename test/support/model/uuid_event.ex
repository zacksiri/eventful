defmodule Eventful.Test.Model.UuidEvent do
  @moduledoc false

  # Only used to generate a migration: there is no model_uuid_events table.
  use Eventful,
    parent: {:model, Eventful.Test.Model},
    actor: {:actor, Eventful.Test.Actor},
    table_name: "model_uuid_events",
    binary_id: true
end
