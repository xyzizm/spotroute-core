# Contributing to SpotRoute

Thank you for helping. Bug reports, ideas and pull requests are welcome.

- Build with `./build-core.sh` and run `./verify.sh` before you open a pull request: every
  self-test must pass.
- Keep changes focused: one fix or one feature per pull request.
- The interface follows one rule: what is clickable looks clickable (hover cell, hand cursor),
  static text never lights up; everything that opens something also closes it, and Esc closes it.
- No new dependencies, no virtual audio driver.

## License of contributions

SpotRoute's open core is licensed under the GNU GPL v3.

By submitting a pull request you agree that your contribution may also be distributed under other licenses, including in the official SpotRoute build that includes closed-source modules.
