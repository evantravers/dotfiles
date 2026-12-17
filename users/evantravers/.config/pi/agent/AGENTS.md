# Global Agent Instructions (personal — evantravers)

## Version control (jj / Jujutsu)

- **NEVER modify history without asking first.** This includes `jj rebase`,
  `jj squash`, `jj abandon`, `jj describe` on committed changes,
  `jj op restore`/`jj op undo`, `jjc fold`, and any operation that rewrites
  or moves existing commits.
- Creating _new_ commits on top of the current stack (e.g. `jjc pick`,
  `jj commit`, `jj new`, `jj describe` for the working-copy change) is fine
  without asking.
- When in doubt whether an operation rewrites history, ask.
