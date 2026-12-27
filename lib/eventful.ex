defmodule Eventful do
  @moduledoc """
  This is the main Eventful module.

  Eventful makes it easy to define your state machines on a given field on your schema.

  You can even have multiple state machines on a single schema.

  Let's define the `Event` module.

      defmodule MyApp.Post.Event do
        alias MyApp.{
          Post,
          User
        }

        use Eventful,
          parent: {:post, Post},
          actor: {:user, User}

        handle(:transitions, using: Post.Transitions)
      end

  You will need to define a `Transitions` module for `MyApp.Post`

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

  In this example we're defining `Transitions` on `:current_state`. Events will be stored using the `Event` schema.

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

  ## Recording without an events table

  An application that keeps its own journal can record transitions there
  instead of in an events table. Name an `Eventful.Recorder` in place of the
  parent and the actor:

      defmodule MyApp.Post.Event do
        alias MyApp.Post

        use Eventful, recorder: MyApp.Journal

        handle(:transitions, using: Post.Transitions)
      end

  The event module then has no schema and no table, so `:table_name` can't be
  given together with `:recorder`. The other options describe the events table
  too and have no effect.
  """

  defmacro __using__(options) do
    case Keyword.get(options, :recorder) do
      nil ->
        using_table(options, __CALLER__)

      recorder ->
        if Keyword.get(options, :table_name) do
          raise CompileError,
            file: __CALLER__.file,
            line: __CALLER__.line,
            description:
              "use Eventful accepts either :recorder or :table_name, not both: " <>
                "an event module with a recorder has no events table"
        end

        using_recorder(expand_alias(recorder, __CALLER__))
    end
  end

  defp using_recorder(recorder) do
    quote do
      import Eventful

      Module.register_attribute(__MODULE__, :eventful_handlers,
        accumulate: true
      )

      @before_compile Eventful

      @doc false
      def __eventful_recorder__, do: unquote(recorder)
    end
  end

  defp using_table(options, env) do
    caller = env.module
    binary_id_type = binary_id_type(Keyword.get(options, :binary_id))
    {parent_relation, parent_module} = Keyword.get(options, :parent)
    {actor_relation, actor_module} = Keyword.get(options, :actor)

    table_name =
      Keyword.get(options, :table_name) || "#{parent_relation}_events"

    quote do
      use Ecto.Schema
      import Ecto.Changeset
      import Eventful

      Module.register_attribute(__MODULE__, :eventful_handlers,
        accumulate: true
      )

      @before_compile Eventful

      if unquote(binary_id_type) do
        @primary_key {:id, unquote(binary_id_type), autogenerate: true}
        @foreign_key_type unquote(binary_id_type)
      end

      schema "#{unquote(table_name)}" do
        belongs_to(unquote(parent_relation), unquote(parent_module))
        belongs_to(unquote(actor_relation), unquote(actor_module))

        field(:domain, :string)

        embeds_one(:metadata, Eventful.Metadata)

        field(:name, :string)

        timestamps(type: :utc_datetime_usec)
      end

      @doc false
      def __eventful__(:parent),
        do: {unquote(parent_relation), unquote(parent_module)}

      def __eventful__(:actor),
        do: {unquote(actor_relation), unquote(actor_module)}

      @doc false
      def changeset(%unquote(caller){} = event, attrs) do
        event
        |> cast(attrs, [:name, :domain])
        |> cast_embed(:metadata)
        |> cast_assoc(unquote(parent_relation))
        |> cast_assoc(unquote(actor_relation))
        |> validate_required([
          :name,
          :domain,
          unquote(parent_relation),
          unquote(actor_relation)
        ])
      end

      def with_metadata(
            %{changes: changes} = resource_changeset,
            actor,
            resource,
            %{name: name, domain: domain} = params
          ) do
        event = %unquote(caller){
          unquote(actor_relation) => actor,
          unquote(parent_relation) => resource
        }

        {resource_changeset,
         changeset(event, %{
           domain: domain,
           name: name,
           metadata: Eventful.Metadata.build(resource, changes, params)
         })}
      end
    end
  end

  defp binary_id_type(true), do: :binary_id
  defp binary_id_type(type) when is_tuple(type), do: type
  defp binary_id_type(_), do: nil

  @doc """
  You can use the handle function to define the handler for a given domain:

      defmodule MyApp.Post.Event do
        alias MyApp.{
          Post,
          User
        }

        use Eventful,
          parent: {:post, Post},
          actor: {:user, User}

        handle(:transitions, using: Post.Transitions)
        handle(:visibilities, using: Post.Visibilities)
      end
  """
  defmacro handle(domain, options) do
    using = options |> Keyword.get(:using) |> expand_alias(__CALLER__)
    string_domain = Atom.to_string(domain)

    quote do
      @eventful_handlers {unquote(string_domain), unquote(using)}
    end
  end

  # Expanding the alias as if inside a function records a runtime reference to
  # the handler or recorder module, so the event module does not have to be
  # recompiled whenever that module changes.
  defp expand_alias({:__aliases__, _, _} = alias, env),
    do: Macro.expand(alias, %{env | function: {:handle, 3}})

  defp expand_alias(other, _env), do: other

  @doc false
  defmacro __before_compile__(env) do
    handlers =
      env.module
      |> Module.get_attribute(:eventful_handlers)
      |> Enum.reverse()

    handle_clauses =
      for {domain, using} <- handlers do
        quote do
          def handle(
                resource,
                actor,
                %{domain: unquote(domain)} = event_params
              ) do
            unquote(using).call(actor, resource, event_params)
          rescue
            FunctionClauseError ->
              Eventful.invalid_event(event_params)
          end
        end
      end

    multi_clauses =
      for {domain, using} <- handlers do
        quote do
          def multi(
                resource,
                actor,
                %{domain: unquote(domain)} = event_params
              ) do
            Eventful.build_multi(unquote(using), actor, resource, event_params)
          rescue
            FunctionClauseError ->
              Eventful.invalid_event(event_params)
          end
        end
      end

    handle_clauses ++ multi_clauses
  end

  @doc false
  # The handler is called through a variable so a custom Eventful.Handler that
  # only implements call/3 compiles without warnings.
  def build_multi(handler, actor, resource, event_params) do
    if Code.ensure_loaded?(handler) and function_exported?(handler, :multi, 3) do
      handler.multi(actor, resource, event_params)
    else
      {:error,
       %Eventful.Error{
         code: :multi_not_supported,
         message: "#{inspect(handler)} does not implement multi/3",
         data: event_params
       }}
    end
  end

  @doc false
  def invalid_event(event_params) do
    {:error,
     %Eventful.Error{
       code: :invalid_transition_event,
       message: "check parameters",
       data: event_params
     }}
  end
end
