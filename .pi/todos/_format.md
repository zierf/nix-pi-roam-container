# Todos: format

One file per task, named `short-title.md`. A task file starts with the metadata block –
no title by default (an author may add one as the first content line if they want):

```md
- status: open        <!-- open | done -->
- created: YYYY-MM-DD
- context: Why did this come up? Where was it noticed?

## What needs to be done

- [ ] First step
- [ ] Second step

## Why not now

- (Reason, what the task waits for, etc.)
```
