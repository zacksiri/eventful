defmodule Eventful.Test.Model.GeneratedEvent do
  @moduledoc false

  # Its table is created by the generator test from the generated migration.
  use Eventful,
    parent: {:model, Eventful.Test.Model},
    actor: {:actor, Eventful.Test.Actor},
    table_name: "model_generated_events"
end
