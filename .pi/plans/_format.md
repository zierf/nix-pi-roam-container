# Plans: format

One file per larger plan, named `plan-short-title.md`. A plan starts with the metadata
block – no title by default (an author may add one as the first content line if they
want):

```md
- status: active       <!-- active | paused | done -->
- created: YYYY-MM-DD

## Goal

What counts as achieved in the end.

## Steps

- [ ] Step 1
- [ ] Step 2

## Open questions

- …
```

Move finished plans to `.pi/plans/done/`.
