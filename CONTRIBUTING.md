# Contributing / 贡献指南

欢迎提交 Issue 和 Pull Request！Please feel free to report bugs and contribute improvements.

1. Fork the repository and create a focused branch.
2. Use macOS 13+ and Swift 5.9+ (Xcode or Command Line Tools).
3. Run `bash ./test.sh` and `bash ./build.sh` before submitting.
4. For UI changes, check light/dark appearance and compact/expanded layouts.
5. For window-switcher changes, test opt-in, shutdown, conflicts and fallback behavior. Do not alter system shortcuts until the restoration guard is ready.
6. Document user-facing changes and update the changelog.

Keep changes small and avoid third-party dependencies without a clear need. Never commit signing identities, credentials, personal logs or screenshots containing sensitive information.

By contributing, you agree that your contribution is distributed under the project's MIT license.
