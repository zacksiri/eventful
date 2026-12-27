# Transactions

`handle/3` runs a transition in its own database transaction. Sometimes the transition has to commit together with other writes, for example an audit journal entry that must never exist without its transition, or the other way round. For that, use `multi/3`: it builds the transition as an `Ecto.Multi` and leaves running it to you.

```
{:ok, transition} =
  MyApp.Post.UserEvent.multi(post, user, %{
    domain: "transitions",
    name: "publish"
  })

transition
|> Ecto.Multi.run(:journal, fn repo, %{event: event, resource: post} ->
  MyApp.Journal.append(repo, event, post)
end)
|> MyApp.Repo.transaction()
```

If the journal is meant to replace the events table, use a [recorder](recorders.md) instead.

`multi/3` takes the same arguments as `handle/3`. Each module that uses `Eventful.Transition` also has `multi/3`, taking the same arguments as `call/3`.

## What happens when

When the Multi is **built**:

- The event has to be a transition from the resource's current state, or you get `{:error, %Eventful.Error{code: :invalid_transition_event}}`.
- The transition's function runs, so [guards](guards.md) that return an error stop it here, and `multi/3` returns that error.
- No database writes happen yet.

When the Multi is **run**:

- The event is inserted (step `:event`) and the resource updated (step `:resource`). With a [recorder](recorders.md), the resource is updated first and the recorder runs as step `:event`.
- If the transition was defined with `transit(changes, Triggers)`, the trigger runs as step `:trigger`.
- The update only applies if the resource is still in the state the transition started from. If another transition moved it after the Multi was built, the transaction returns `{:error, :resource, changeset, changes_so_far}` with `"is stale"` on the state field, and nothing is written.

## Results

`Repo.transaction/1` returns the Multi's results as a map, not an `Eventful.Transition`: `%{event: event, resource: resource}`, plus `:trigger` when there is one and your own steps.

The step names `:event`, `:resource` and `:trigger` are taken, so give your own steps other names. Two transitions can't be combined in one Multi for the same reason.

## Custom handlers

`multi/3` is an optional callback of `Eventful.Handler`. A handler you wrote by hand that only implements `call/3` still works with `handle/3`. Called through `multi/3`, it returns `{:error, %Eventful.Error{code: :multi_not_supported}}`.
