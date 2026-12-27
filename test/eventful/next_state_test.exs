defmodule Eventful.NextStateTest do
  @moduledoc false

  use ExUnit.Case, async: true

  alias Eventful.Test.{
    Document,
    Model
  }

  defmodule Ambiguous do
    @moduledoc false
    use Eventful.Transition, repo: Eventful.Test.Repo

    Model
    |> transition([from: "a", to: "b", via: "go"], fn c -> transit(c) end)

    Document
    |> transition([from: "a", to: "c", via: "go"], fn c -> transit(c) end)

    # The same transition for two schemas leads to one state.
    Model
    |> transition([from: "a", to: "b", via: "step"], fn c -> transit(c) end)

    Document
    |> transition([from: "a", to: "b", via: "step"], fn c -> transit(c) end)
  end

  defmodule OwnNextState do
    @moduledoc false
    use Eventful.Transition, repo: Eventful.Test.Repo

    def next_state(:own, _event_name), do: :own_result

    Model
    |> transition([from: "a", to: "b", via: "go"], fn c -> transit(c) end)
  end

  defmodule Empty do
    @moduledoc false
    use Eventful.Transition, repo: Eventful.Test.Repo
  end

  test "returns the state the event leads to" do
    assert Document.Transitions.next_state("draft", "publish") ==
             {:ok, "published"}

    assert Document.Transitions.next_state("draft", "revise") == {:ok, "draft"}
  end

  test "works for transitions recorded in an events table" do
    assert Model.Transitions.next_state("created", "process") ==
             {:ok, "processing"}
  end

  test "does not run guards" do
    # The guard on "pause" refuses it at the first version.
    assert Model.Transitions.next_state("processing", "pause") ==
             {:ok, "paused"}
  end

  test "returns an error for a transition outside the state machine" do
    assert Document.Transitions.next_state("archived", "publish") == :error
    assert Document.Transitions.next_state("draft", "unknown") == :error
    assert Document.Transitions.next_state(nil, "publish") == :error
    assert Empty.next_state("draft", "publish") == :error
  end

  test "returns an error rather than choose between states" do
    assert Ambiguous.next_state("a", "go") == :error
    assert Ambiguous.next_state("a", "step") == {:ok, "b"}
  end

  test "does not replace a function the module already defines" do
    assert OwnNextState.next_state(:own, "go") == :own_result

    assert_raise FunctionClauseError, fn ->
      OwnNextState.next_state("a", "go")
    end
  end
end
