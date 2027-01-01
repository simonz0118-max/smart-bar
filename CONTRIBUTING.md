# Contributing

Thanks for helping with Smart Bar.

## Setup

```bash
python3 -m pip install "./hub[avatars]"
PYTHONPATH=hub python3 -m unittest discover -s hub/tests -v
```

The macOS bar builds with SwiftPM on macOS 13+. Building the app from source needs full Xcode; Command Line Tools alone cannot compile the SwiftUI macros.

```bash
cd bar && swift build && swift test
```

## Pull requests

1. Keep Classic as the default theme and do not change its layout unless the issue asks for it.
2. Do not commit tokens, `~/.smartbar` data, LAN addresses, or personal agent names.
3. Add or update tests for hub behavior.
4. Update the three READMEs when the install flow or API changes.
5. Run the hub tests and `swift test` before opening the PR.
6. Keep the default path free of addresses, tokens, and setup steps.

## Design notes

- Agents talk to the hub. The dock is an operator client.
- The hub stays standard-library Python, with optional Pillow for avatar conversion.
- New participant fields belong in `config.json` / `bar.json`, not in source constants.
