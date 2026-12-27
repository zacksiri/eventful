defmodule Eventful.SameStateTest do
  @moduledoc false

  # Pins how a transition to the same state behaves with an events table. A
  # recorder checks more, see Eventful.RecorderTest.
  use Eventful.DataCase

  alias Eventful.Test.Actor

  defmodule Revisable do
    @moduledoc false
    use Eventful.Transitable
    use Ecto.Schema
    import Ecto.Changeset

    __MODULE__.Transitions
    |> governs(:current_state,
      on: __MODULE__.Event,
      lock: :current_state_version
    )

    schema "models" do
      field(:current_state, :string, default: "created")
      field(:current_state_version, :integer, default: 0)

      timestamps(inserted_at: false, type: :utc_datetime_usec)
    end
  end

  defmodule Revisable.Event do
    @moduledoc false
    use Eventful,
      parent: {:model, Eventful.SameStateTest.Revisable},
      actor: {:actor, Eventful.Test.Actor},
      table_name: "model_events"

    handle(:transitions, using: Eventful.SameStateTest.Revisable.Transitions)
  end

  defmodule Revisable.Transitions do
    @moduledoc false
    use Eventful.Transition, repo: Eventful.Test.Repo

    Eventful.SameStateTest.Revisable
    |> transition(
      [from: "created", to: "created", via: "revise"],
      fn changes -> transit(changes) end
    )
  end

  test "without a recorder, it does not check or raise the lock version" do
    revisable = Repo.insert!(%Revisable{})
    actor = Repo.insert!(%Actor{name: "zack"})
    params = %{domain: "transitions", name: "revise"}

    for _ <- 1..2 do
      assert {:ok, %{event: event, resource: resource}} =
               Revisable.Event.handle(revisable, actor, params)

      assert event.metadata.changes == %{}
      assert resource.current_state_version == 0
    end

    assert Repo.get!(Revisable, revisable.id).current_state_version == 0
    assert Repo.aggregate(Revisable.Event, :count) == 2
  end

  test "without a recorder, it does not change updated_at" do
    updated_at = ~U[2020-01-01 00:00:00.000000Z]
    revisable = Repo.insert!(%Revisable{updated_at: updated_at})
    actor = Repo.insert!(%Actor{name: "zack"})

    assert {:ok, %{resource: %{updated_at: ^updated_at}}} =
             Revisable.Event.handle(revisable, actor, %{
               domain: "transitions",
               name: "revise"
             })

    assert Repo.get!(Revisable, revisable.id).updated_at == updated_at
  end
end
