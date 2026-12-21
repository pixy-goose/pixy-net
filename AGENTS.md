# Working on PIXY Net

This guidance applies throughout the repository. The current phase is
documentation only. Leave networking code for a future implementation task.

## PIXY Autonomous Engineering Policy

- Break each assigned milestone into small, testable tasks. Work through
  them autonomously, including routine implementation and verification,
  without waiting for step-by-step instructions. Stay within the assigned scope.
- Work on a feature branch. Never commit directly to `main`. Commit
  frequently, with each message explaining the change and its purpose.
- Write and run tests for each change. Fix failures and rerun the affected
  checks before marking the work complete.
- Keep documentation and [project status](docs/PROJECT.md#project-status)
  current as work progresses. Record what was verified and what remains open.
- Open a pull request for each completed milestone. Merge only after all
  required checks pass and all configured approval requirements are met.
- Stop if blocked, if continuing would be unsafe, or if the available
  budget is exhausted. Report progress, the reason for stopping and what
  is needed to resume.

## Where to make changes

- [Project](docs/PROJECT.md) defines PIXY's purpose, scope, and priorities.
- [Architecture](docs/ARCHITECTURE.md) describes the design direction and open technical questions.
- [Decisions](docs/DECISIONS.md) records agreed choices. Update it when a decision is made or revised.

## Working rules

- Verify Goose capabilities against relevant documentation, source, or a reproducible example. Record the evidence when a design depends on it.
- Mark unverified technical choices **TBD**. Keep proposals separate from agreed decisions.
- Explain trade-offs using the project priorities. Justify any proposed dependency.
- Keep each topic in one place, link to it elsewhere, and check links after edits.
