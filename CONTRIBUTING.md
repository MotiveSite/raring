# Contributing

Open a GitHub issue for a proposed behavior change or a reproducible bug. Include the watch model, firmware, app version and steps to reproduce. Use the [private reporting route](SECURITY.md) for security issues. Don't attach Garmin data, keys, unredacted logs or screenshots with personal information.

Start with the [goal or watch story](README.md) your change serves and link it in your pull request. Follow the [build instructions](README.md#build-and-install-a-test-package), create a branch, and add or update synthetic tests for the behavior you change. Run `just check` and include the result in the pull request. Say which device and simulator version you tested, and distinguish hardware results from simulator results.

Raring's app owns the scores and goals. The face only displays timestamped readings from the app. Don't treat a missing reading as a zero or add a second score for the same question.

Contributions are licensed under the repository's [MIT License](LICENSE).
