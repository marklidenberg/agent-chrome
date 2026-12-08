# agent-chrome

Each agent its own Chrome: an instant clone of one agent profile, driven over CDP, never taking the user's focus.

## Installation

```bash
git clone https://github.com/marklidenberg/agent-chrome && cd agent-chrome
./install.sh  # ~/.local/bin/agent-chrome
agent-chrome base
```

## Usage

```bash
agent-chrome open [<url>] [--desktop]  # its Chrome, the CDP address printed; again: a new tab
agent-chrome close
agent-chrome status
agent-chrome login <url>               # the user logs in to base, for every agent
agent-chrome base [--force]            # base from the user's Chrome: extensions, bookmarks
agent-chrome help                      # all an agent needs
```

- `--who <name>`: `$AGENT_CHROME_WHO`, else `default`
- `--desktop`: a macOS Desktop of its own, needs [mac-queue](https://github.com/marklidenberg/mac-queue)
- A clone of the user's own profile carries no logins, Chrome's key stays behind; a clone of base keeps them

```text
~/Library/Application Support/agent-chrome/
  base/          the agent profile: extensions, bookmarks, logins
  runs/<who>/    an agent's Chrome: an APFS clone of base
```

## License

MIT License

## Author

Mark Lidenberg [marklidenberg@gmail.com](mailto:marklidenberg@gmail.com)
