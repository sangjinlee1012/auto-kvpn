# Tests

The offline tests. None signs in to KAIST, reads Messages or the login Keychain, or changes routes. Run them all
with `./scripts/test.sh`.

- `*.swift` are Swift Testing suites for the app and the helper, built by `Package.swift`, and the stand-ins they
  share: `SimulatedKernel.swift` for the kernel routing table, `HelperFixtures.swift` for helper states,
  `MachineBench.swift` for a connection machine on a hand-moved clock, `StateExplorer.swift` for every state the
  machine reaches from launch, `ControllerFixture.swift` for the
  controller with every system boundary replaced, and `Waiting.swift` for waiting on real child processes,
  sockets and timers without a fixed time.
- `test_*.py` are `unittest` tests for the sign-in worker, the gateway client, the Messages reader, the installer
  and the packaged runtime. `support.py` makes the repository's Python modules importable. The packaged-runtime
  tests in `test_runtime.py` need a build, so `./scripts/build.sh` runs them and `test.sh` skips them.

The [quality scenarios](../docs/architecture/10-quality-requirements.md) link the test files that check them. [Tests](../docs/developer/development.md#tests) in
the development guide explains how the tests are built and what they cannot show.
