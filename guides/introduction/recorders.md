# Recorders

By default Eventful stores every transition in an events table. If your application already keeps its own journal, you can record transitions there instead, and leave the events table out.

## Which one to use

Use the **events table** if you want an audit trail and have none yet. Eventful defines the schema, generates the migration, and lets you load the events of a record through an association.

Use a **recorder** if your application already has an append-only journal that is its source of truth. Every transition is then recorded once, in the journal, in the same transaction as the change it describes. You define how entries are stored, and you read them back yourself: Eventful has no events to load in this mode.

If you want both the events table and a journal entry, keep the events table and add the entry with [`multi/3`](transactions.md).

## Defining a recorder

Name the recorder in the event module, in place of the parent and the actor:

```
defmodule MyApp.Post.Event do
  alias MyApp.Post

  use Eventful, recorder: MyApp.Journal

  handle(:transitions, using: Post.Transitions)
end
```

The recorder is a module with one function, `record/3`:

```
defmodule MyApp.Journal do
  @behaviour Eventful.Recorder

  alias MyApp.Journal.Entry

  @impl true
  def record(repo, %Eventful.Record{} = record, %{resource: post}) do
    repo.insert(%Entry{
      kind: "post." <> record.name,
      subject_id: post.id,
      subject_version: post.current_state_version,
      from: record.from,
      to: record.to
    })
  end
end
```

Transitions, guards, triggers and `governs/3` stay the same. The event module has no table, so `:table_name` can't be given with `:recorder`, and `mix eventful.gen.migration` refuses the module.

`Eventful.Record` describes the transition. Its `resource` is the record before the transition, and the last argument holds the updated one. The parameters can be any term. Eventful passes them on untouched, so check them before you store them.

A guard receives the `Eventful.Record` in place of the event changeset:

```
fn {post_changeset, %Eventful.Record{actor: actor}} = changes ->
  if MyApp.can_publish?(actor, post_changeset.data),
    do: transit(changes),
    else: {:error, "guard failed"}
end
```

## Recording the actor

With an events table, an actor is required and stored through the actor association. With a recorder, Eventful passes on whatever you gave as the actor. It doesn't have to be an Ecto struct, and Eventful doesn't store, cast or check it. A missing actor (`nil`) is accepted too, so refuse it in the recorder if every entry needs one:

```
def record(repo, %Eventful.Record{actor: %User{} = user} = record, %{resource: post}) do
  repo.insert(%Entry{
    kind: "post." <> record.name,
    subject_id: post.id,
    actor_id: user.id
  })
end

def record(_repo, %Eventful.Record{}, _changes), do: {:error, :actor_required}
```

The last clause matches a missing actor and any other value that isn't a `User`. Its error rolls the transition back.

What you store is your choice. An ID points to a record that can change or be deleted later. A name or a key keeps the entry readable without that record, but doesn't follow a rename.

Take the actor from what your application has authenticated, such as the signed-in user, and not from request parameters.

## What happens when

The steps have the same names as with an events table, in both `handle/3` and `multi/3`, but the resource comes first:

1. `:resource` updates the record. If the record has moved since it was loaded, the transition is stale and stops here. The recorder isn't called.
2. `:event` calls the recorder.
3. `:trigger` runs the trigger, if there is one. It receives what the recorder returned as its event.

All of it is one transaction. If the recorder or the trigger returns `{:error, reason}`, nothing is written, and the error names the step that failed:

- `handle/3` returns `{:error, %Eventful.Error{code: :event, message: reason}}` for the recorder, and the same with `code: :trigger` for the trigger.
- A Multi that you run yourself returns `{:error, :event, reason, changes_so_far}` for the recorder, and the same with `:trigger` for the trigger.

What the recorder returns in `{:ok, value}` becomes the `event` of the transition.

Accept every transition in `record/3`. If none of its clauses match, `handle/3` reports the `FunctionClauseError` as an `:invalid_transition_event` error, as it does for an event that isn't in the state machine.

## Transitions to the same state

Some events don't change the state, such as revising a draft:

```
Post
|> transition([from: "draft", to: "draft", via: "revise"], fn changes ->
  transit(changes)
end)
```

With a recorder, such a transition is checked like any other: the record still has to be in the state it was loaded in. If the field is governed with a `:lock`, the version has to match and goes up by one, so every journal entry has its own version. Without a lock, two processes that revise the same draft both succeed.

The record is updated, so an `updated_at` timestamp changes too. The `changes` of the `Eventful.Record` are empty.

With an events table, a transition to the same state doesn't update the record. Neither the previous state nor the version is checked.

## Replaying the journal

An application that rebuilds its records from the journal can check each entry against the state machine with `next_state/2`, without performing the transition again:

```
MyApp.Post.Transitions.next_state("draft", "publish")
#=> {:ok, "published"}

MyApp.Post.Transitions.next_state("archived", "publish")
#=> :error
```

It runs no guards, doesn't use the database and calls no recorder. If one state and event name lead to more than one state, it returns `:error`.

It checks against the transitions as they are defined now. If you remove a transition that old entries used, those entries no longer pass.
