

# Eventful

![](https://github.com/zacksiri/eventful/workflows/Elixir%20CI/badge.svg) [![Hex.pm](https://img.shields.io/hexpm/v/eventful.svg)](https://hex.pm/packages/eventful) [![Documentation](https://img.shields.io/badge/documentation-gray)](https://hexdocs.pm/eventful)

Eventful is a library for anyone who needs a trackable state machine. With transitions and triggers and guards.

## Installation

You can add `eventful` to your list of dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:eventful, "~> 3.4.0"}
  ]
end
```

Eventful is a state machine library with an audit trail for your schemas. You can attach a state machine to any schema in your application.

In the following we will use a blogging app as an example. Let's imagine you had a schema like the following to store your blog post.

```elixir
defmodule MyApp.Post do
  use Ecto.Schema
  import Ecto.Changeset

  schema "posts" do
    field :title, :string
    field :content, :string
  end

  def changeset(resource, attrs) do
    resource
    |> cast(attrs, [:title, :content])
  end
end
```

## Event Schema

Let's imagine you want the ability to track the `state` of this post. You may have a collaboration feature where posts can be put into `draft` or `published` state, moreover you also want to track who did the transition. Let's assume you have a `User` schema of some kind. You could define an `Event` module like the following:

```elixir
defmodule MyApp.Post.UserEvent do
  alias MyApp.{
    Post,
    User
  }

  use Eventful,
    parent: {:post, Post},
    actor: {:user, User},
    table_name: "post_user_events"
end
```

## Migration

The events table needs a migration. Generate it from the event schema:

```bash
mix eventful.gen.migration MyApp.Post.UserEvent
```

The generator reads the table name, the parent and actor foreign keys and the id type from the `use Eventful` options, and writes `priv/repo/migrations/<timestamp>_create_post_user_events.exs`:

```elixir
defmodule MyApp.Repo.Migrations.CreatePostUserEvents do
  use Ecto.Migration

  def change do
    create table(:post_user_events, primary_key: false) do
      add(:id, :bigserial, primary_key: true)
      add(:name, :string, null: false)
      add(:domain, :string, null: false)
      add(:metadata, :map, default: "{}")

      add(:post_id, references(:posts, on_delete: :restrict, type: :bigserial), null: false)
      add(:user_id, references(:users, on_delete: :restrict, type: :bigserial), null: false)

      timestamps(type: :utc_datetime_usec)
    end

    create(index(:post_user_events, [:post_id]))
    create(index(:post_user_events, [:user_id]))
  end
end
```

It takes the same `-r`/`--repo` and `--migrations-path` options as `mix ecto.gen.migration`. Key types are always written out (`:bigserial` for integer ids), so your repo's `:migration_primary_key` and `:migration_foreign_key` settings can't make the table differ from the schema. With `binary_id: true` the table gets a `:binary_id` primary key and `type: :binary_id` foreign keys.

Without `table_name:`, the table is named after the parent relation. For this schema:

```elixir
defmodule MyApp.Post.Event do
  use Eventful,
    parent: {:post, MyApp.Post},
    actor: {:user, MyApp.User}
end
```

```bash
mix eventful.gen.migration MyApp.Post.Event
```

writes `<timestamp>_create_post_events.exs`, which creates `post_events` with the same columns and indexes. If a parent has more than one event schema, give each its own `table_name:` so they don't share the default table.

If you write the migration by hand, use `timestamps(type: :utc_datetime_usec)`: the event schema stores microsecond timestamps, and plain `timestamps()` would drop the microseconds on Postgres.

## State Machine
Next you'll need to define your `Transitions` this will allow you to define which states the post can transition to.

```elixir
defmodule MyApp.Post.Transitions do
  use Eventful.Transition, repo: MyApp.Repo

  @behaviour Eventful.Handler

  alias MyApp.Post

  Post
  |> transition([from: "draft", to: "published", via: "publish"], fn changes ->
    transit(changes)
  end)

  Post
  |> transition([from: "published", to: "draft", via: "drafting"], fn changes ->
    transit(changes)
  end)
end
```

Next you'll need to add some field to your `Post` schema which will be used to track the transitions. In this case let's add `:current_state` as the field and also define how the field is governed.

```elixir
defmodule MyApp.Post do
  # ...

  use Eventful.Transitable

  alias __MODULE__.UserEvent
  alias __MODULE__.Transitions

  Transitions
  |> governs(:current_state, on: UserEvent)

  schema "posts" do
    field :title, :string
    field :content, :string

    field :current_state, :string, default: "draft"
  end

  # ...
end
```

Also be sure to define the handler in your `UserEvent` module

```elixir
defmodule MyApp.Post.UserEvent do
  alias MyApp.{
    Post,
    User
  }

  use Eventful,
    parent: {:post, Post},
    actor: {:user, User},
    table_name: "post_user_events"

  handle(:transitions, using: Post.Transitions)
end

defimpl Eventful.Transit, for: MyApp.Post do
  alias MyApp.Post.UserEvent

  def perform(post, user, event_name, options \\ []) do
    comment = Keyword.get(options, :comment)
    parameters = Keyword.get(options, :parameters, %{})

    UserEvent.handle(post, user, %{
      domain: "transitions", 
      name: event_name,
      comment: comment,
      parameters: parameters
    })
  end
end
```

You'll also need to add a migration for the post. You can use `:string` or if you prefer `:citext` for your `:current_state` field.

```elixir
defmodule MyApp.Repo.Migrations.AddCurrentStateToPosts do
  use Ecto.Migration

  def change do
    alter table(:posts) do
      add(:current_state, :citext, default: "draft", null: false)
    end

    create(index(:posts, [:current_state]))
  end
end
```

### Optimistic locking and triggers

To use optimistic locking, pass `lock: :current_state_version` to `governs/3`, add `field :current_state_version, :integer, default: 0` to the schema, and add the corresponding integer column to the migration.

To run a trigger for the published state, define a trigger module:

```elixir
defmodule MyApp.Post.Triggers do
  use Eventful.Trigger

  MyApp.Post
  |> trigger([currently: "published"], fn _event, post ->
    {:ok, post}
  end)
end
```

In the publish transition, call `transit(changes, MyApp.Post.Triggers)` to invoke that module.

## Transitioning the State

That's it! That's how your set up your first auditable state machine on your schema. You can how transition the post from state to state.

```elixir
{:ok, transition} = Eventful.Transit.perform(post, user, "publish")
```

## Using your own journal

If your application already keeps an append-only journal, Eventful can record transitions there instead of in an events table. Name a recorder in the event module:

```elixir
defmodule MyApp.Post.Event do
  use Eventful, recorder: MyApp.Journal

  handle(:transitions, using: MyApp.Post.Transitions)
end

defmodule MyApp.Journal do
  @behaviour Eventful.Recorder

  @impl true
  def record(repo, %Eventful.Record{} = record, %{resource: post}) do
    # Append to your journal and return {:ok, entry} or {:error, reason}.
  end
end
```

The recorder runs in the transition's transaction, after the record is updated. If it returns an error, the transition is rolled back. See the [recorders guide](guides/introduction/recorders.md) for when to use a recorder and when to use the events table.

## SQLite

Eventful works with SQLite through [`ecto_sqlite3`](https://hex.pm/packages/ecto_sqlite3) as well as with Postgres. Its test suite runs against both in CI.

The migrations above need two changes:

- SQLite has no `citext`, so use `:string` for the state field. Comparisons on it are case-sensitive, which is fine as long as your transitions use the same casing as the stored states.
- The `metadata` column is `:map`, which `ecto_sqlite3` stores as JSON text. `default: "{}"` works as written.

```elixir
defmodule MyApp.Repo.Migrations.CreatePostUserEvents do
  use Ecto.Migration

  def change do
    alter table(:posts) do
      add(:current_state, :string, default: "draft", null: false)
    end

    create(index(:posts, [:current_state]))

    create table(:post_user_events) do
      add(:name, :string, null: false)
      add(:domain, :string, null: false)
      add(:metadata, :map, default: "{}")

      add(:post_id, references(:posts, on_delete: :restrict), null: false)
      add(:user_id, references(:users, on_delete: :restrict), null: false)

      timestamps()
    end

    create(index(:post_user_events, [:post_id]))
    create(index(:post_user_events, [:user_id]))
  end
end
```

### Concurrent transitions

SQLite allows one writer at a time, so transitions that run at the same time are applied one after another. Eventful still checks the state each transition started from. If two transitions start from the same state, the first one commits. The second sees that the record has moved and returns `{:error, %Eventful.Error{code: :resource}}`, with `"is stale"` on the state field. It writes no event.

A transition waits for the write lock for up to the connection's `busy_timeout`, 2 seconds by default. If it waits longer, it raises `Exqlite.Error` ("Database busy") instead of returning an error. If your app has long write transactions, raise `busy_timeout` in your repo's config.

## Copyright and License

Copyright (c) 2022, Zack Siri.

Eventful source code is licensed under the [MIT License](LICENSE.md).
