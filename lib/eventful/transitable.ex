defmodule Eventful.Transitable do
  @moduledoc """
  This module is the one you'll use to define your main schema which require the state machine.

  For example imagine the following:

      defmodule MyApp.Post do
        use Ecto.Schema
        import Ecto.Changeset

        schema "posts" do
          field :current_state, :string, default: "created"
        end
      end

  You can add a state machine like this assuming you've setup the `Event` module already:

      defmodule MyApp.Post do
        use Ecto.Schema
        import Ecto.Changeset

        use Eventful.Transitable

        alias __MODULE__.Event
        alias __MODULE__.Transitions

        Transitions
        |> governs(:current_state, on: Event)

        schema "posts" do
          field :current_state, :string, default: "created"
        end
      end

  You can also setup multiple state machines with multiple fields:

      defmodule MyApp.Post do
        use Ecto.Schema
        import Ecto.Changeset

        use Eventful.Transitable

        alias __MODULE__.Event
        alias __MODULE__.Transitions
        alias __MODULE__.Visibilities

        # You can optionally use locks
        Transitions
        |> governs(:current_state, on: Event, lock: :current_state_version)

        Visibilities
        |> governs(:visibility, on: Event)

        schema "posts" do
          field :current_state, :string, default: "created"
          field :current_state_version, :integer, default: 0

          field :visibility, :string, default: "private"
        end
      end
  """

  defmacro __using__(_options) do
    quote do
      Module.register_attribute(__MODULE__, :governors, accumulate: true)

      @before_compile {unquote(__MODULE__), :__before_compile__}

      import Eventful.Transitable
    end
  end

  defmacro __before_compile__(_env) do
    quote do
      def governors(), do: @governors

      def state_changeset(%_{} = resource, attrs) do
        fields = Enum.map(@governors, fn g -> g.governs end)

        changeset = cast(resource, attrs, fields)

        @governors
        |> Enum.reduce(changeset, fn g, acc ->
          changeset =
            validate_inclusion(acc, g.governs, g.module.valid_states())

          if Map.has_key?(changeset.changes, g.governs) do
            changeset
            |> require_previous_state(g.governs)
            |> maybe_apply_lock(g.lock)
          else
            changeset
          end
        end)
      end

      # Only update the row if the governed field still holds the value
      # the transition was matched against. A concurrent transition that
      # already moved the record makes the update stale, so the event
      # insert is rolled back with it.
      defp require_previous_state(changeset, field) do
        previous_state = Map.get(changeset.data, field)

        %{
          changeset
          | filters: Map.put(changeset.filters, field, previous_state)
        }
      end

      defp maybe_apply_lock(changeset, nil), do: changeset

      defp maybe_apply_lock(changeset, field) when is_atom(field),
        do: optimistic_lock(changeset, field)
    end
  end

  @doc """
  The governs function allows you to define governance on each of your fields.

      Transitions
      |> governs(:current_state, on: Event)
  """
  defmacro governs(module, field, options) do
    on = Keyword.fetch!(options, :on)
    lock = Keyword.get(options, :lock)

    quote do
      @governors %{
        module: unquote(module),
        governs: unquote(field),
        via: unquote(on),
        lock: unquote(lock)
      }
    end
  end
end
