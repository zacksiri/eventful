defmodule Eventful.Transition do
  @enforce_keys [:event, :resource]
  defstruct [:event, :resource, :trigger]

  @type t :: %__MODULE__{
          event: any,
          resource: struct,
          trigger: map | nil
        }

  @moduledoc """
  This module providers the macros for building the transition modules

  Here is an example:

      defmodule MyApp.Post.Transitions do
        use Eventful.Transition, repo: MyApp.Repo

        @behaviour Eventful.Handler

        alias MyApp.Post

        Post
        |> transition([from: "created", to: "published", via: "publish", fn changes ->
          transit(changes)
        end)

        Post
        |> transition([from: "created", to: "deleted", via: "delete", fn changes ->
          transit(changes)
        end)
      end

  You can also define multiple state machines for example for a given `post` you can also have a machine for your `:visibility` field

      defmodule MyApp.Post.Visibilities do
        use Eventful.Transition, repo: MyApp.Repo, eventful_state: :visibility

        @behaviour Eventful.Handler

        alias MyApp.Post

        Post
        |> transition([from: "private", to: "public", via: "publicize", fn changes ->
          transit(changes)
        end)

        Post
        |> transition([from: "public", to: "private", via: "privatize", fn changes ->
          transit(changes)
        end)
      end

  ## Replaying transitions

  Every transition module has `next_state/2`, which checks an event against the
  state machine without performing it:

      MyApp.Post.Transitions.next_state("created", "publish")
      #=> {:ok, "published"}

      MyApp.Post.Transitions.next_state("deleted", "publish")
      #=> :error

  It only looks at the transitions defined in the module: no guard, database or
  recorder is involved. It also returns `:error` if one state and event name
  lead to more than one state.
  """
  defmacro __using__(options \\ []) do
    repo = Keyword.get(options, :repo)
    timeout = Keyword.get(options, :timeout, 15_000)

    quote do
      Module.register_attribute(__MODULE__, :transitions, accumulate: true)

      @before_compile {unquote(__MODULE__), :__before_compile__}

      alias Ecto.Multi

      import Eventful.Transition

      @eventful_state Keyword.get(
                        unquote(options),
                        :eventful_state,
                        :current_state
                      )

      # Records the event and updates the resource in one transaction. When
      # the transition is reached through multi/3, the transaction is not
      # run and {:ok, %Ecto.Multi{}} is returned instead.
      @spec transit(
              {Ecto.Changeset.t(), Ecto.Changeset.t() | Eventful.Record.t()}
            ) ::
              {:ok, Eventful.Transition.t() | Ecto.Multi.t()}
              | {:error, Eventful.Error.t()}
      def transit(changes) do
        Eventful.Transition.transit(changes, nil,
          transitions: __MODULE__,
          state: @eventful_state,
          repo: unquote(repo),
          timeout: unquote(timeout)
        )
      end

      # Like transit/1, and runs the trigger module in the same transaction.
      @spec transit(
              {Ecto.Changeset.t(), Ecto.Changeset.t() | Eventful.Record.t()},
              module
            ) ::
              {:ok, Eventful.Transition.t() | Ecto.Multi.t()}
              | {:error, Eventful.Error.t()}
      def transit(changes, trigger) do
        Eventful.Transition.transit(changes, trigger,
          transitions: __MODULE__,
          state: @eventful_state,
          repo: unquote(repo),
          timeout: unquote(timeout)
        )
      end
    end
  end

  defmacro __before_compile__(_env) do
    quote do
      def all, do: @transitions

      def valid_states do
        @transitions
        |> Enum.map(fn t -> [t.from, t.to] end)
        |> List.flatten()
        |> Enum.uniq()
      end

      def possible_events(resource) do
        Enum.filter(@transitions, fn state ->
          state.from == Map.get(resource, @eventful_state)
        end)
      end

      unquote(next_state())

      if @transitions != [] do
        # Runs the transition for the event in params and commits it.
        def call(actor, resource, params) do
          Eventful.Transition.with_mode(:transaction, fn ->
            __eventful_transition__(actor, resource, params)
          end)
        end

        # Builds the transition for the event in params without running it:
        # {:ok, %Ecto.Multi{}} with the steps :event, :resource and, with a
        # trigger, :trigger. With a recorder, :resource comes first. Guards
        # in the transition body still run here.
        def multi(actor, resource, params) do
          Eventful.Transition.with_mode(:multi, fn ->
            __eventful_transition__(actor, resource, params)
          end)
        end
      end
    end
  end

  defp next_state do
    quote do
      # An existing transitions module may already have its own next_state/2.
      unless Module.defines?(__MODULE__, {:next_state, 2}) do
        @doc """
        Returns the state that the event leads to from the given state.

        It only looks at the transitions defined in this module: no guard,
        database or recorder is involved. Returns `:error` if there is no such
        transition, or if there are several that lead to different states.
        """
        @spec next_state(any, any) :: {:ok, any} | :error
        def next_state(state, event_name) do
          states =
            for %{from: ^state, via: ^event_name, to: to} <- @transitions,
                uniq: true,
                do: to

          case states do
            [next_state] -> {:ok, next_state}
            _ -> :error
          end
        end
      end
    end
  end

  @mode_key {__MODULE__, :mode}

  @doc false
  # Runs `fun` with transit/1,2 either committing (:transaction) or returning
  # the Ecto.Multi (:multi). The mode is set for this process only, for the
  # duration of `fun`, and the previous mode is restored afterwards, so a
  # transition run from inside another one gets its own mode.
  @spec with_mode(:transaction | :multi, (-> result)) :: result when result: any
  def with_mode(mode, fun) when mode in [:transaction, :multi] do
    previous = Process.put(@mode_key, mode)

    try do
      fun.()
    after
      if previous,
        do: Process.put(@mode_key, previous),
        else: Process.delete(@mode_key)
    end
  end

  @doc false
  def transit(changes, trigger, options) do
    multi =
      changes
      |> build_multi(options)
      |> maybe_run_trigger(trigger)

    case Process.get(@mode_key, :transaction) do
      :multi ->
        {:ok, multi}

      :transaction ->
        run(
          multi,
          Keyword.fetch!(options, :repo),
          Keyword.fetch!(options, :timeout)
        )
    end
  end

  # The recorder runs after the update, so it sees the updated resource and
  # never runs for a stale transition.
  defp build_multi({changeset, %Eventful.Record{} = record}, options) do
    recorder =
      Eventful.Recorder.fetch!(record, Keyword.fetch!(options, :transitions))

    Ecto.Multi.new()
    |> update_resource(changeset, options)
    |> Ecto.Multi.run(:event, &recorder.record(&1, record, &2))
  end

  defp build_multi({changeset, event_changeset}, options) do
    Ecto.Multi.new()
    |> Ecto.Multi.insert(:event, event_changeset)
    |> update_resource(changeset, options)
  end

  defp update_resource(multi, changeset, options) do
    Ecto.Multi.update(multi, :resource, changeset,
      stale_error_field: Keyword.fetch!(options, :state)
    )
  end

  defp maybe_run_trigger(multi, nil), do: multi

  defp maybe_run_trigger(multi, trigger),
    do: Ecto.Multi.run(multi, :trigger, trigger, :call, [])

  defp run(multi, repo, timeout) do
    case repo.transaction(multi, timeout: timeout) do
      {:ok, transaction} ->
        {:ok,
         %__MODULE__{
           event: transaction.event,
           resource: transaction.resource,
           trigger: Map.get(transaction, :trigger)
         }}

      {:error, code, message, data} ->
        {:error, %Eventful.Error{code: code, message: message, data: data}}

      {:error, value} ->
        {:error, %Eventful.Error{code: :transaction, message: value}}
    end
  end

  @doc """
  The transition macro allows you to define the state machine for your transitions

      Post
      |> transition([from: "created", to: "published", via: "publish", fn changes ->
        transit(changes)
      end)
  """
  defmacro transition(module, options, expression) do
    caller_module = __CALLER__.module

    caller =
      caller_module
      |> Macro.underscore()
      |> String.split("/")
      |> List.last()

    current_state = Keyword.get(options, :from)
    to_state = Keyword.get(options, :to)
    event_name = Keyword.get(options, :via)

    quote do
      @transitions %{
        from: unquote(current_state),
        to: unquote(to_state),
        via: unquote(event_name)
      }

      @doc false
      def __eventful_transition__(
            actor,
            %unquote(module){@eventful_state => unquote(current_state)} =
              resource,
            %{domain: unquote(caller), name: unquote(event_name)} = params
          ) do
        governor =
          Enum.find(unquote(module).governors(), fn governor ->
            governor.module == unquote(caller_module)
          end)

        resource
        |> unquote(module).state_changeset(%{
          @eventful_state => unquote(to_state)
        })
        |> Eventful.Recorder.with_event(
          governor,
          unquote(to_state),
          actor,
          resource,
          params
        )
        |> unquote(expression).()
      end
    end
  end
end
