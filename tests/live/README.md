# Live tests

`run.sh` starts the real agent programs and checks that they call the jt-forge hooks and obey them.
It uses your model quota, so it asks first. `tests/run-all.sh` does not start it.
`tests/test-live-runner.sh` tests the runner itself with fake programs.
For the results, the limits, and the commands, see [docs/verified.md](../../docs/verified.md).
