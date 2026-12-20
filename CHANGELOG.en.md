# Changes

## 1.0.7

- Transfer settings and custom strategies in one file.
- Improved network recovery after waking from sleep.
- Sustained slowdowns are recorded in the log.
- YouTube TCP window adjustment is on by default for Windows strategies.
- Adaptive mode accounts for failures and speed fluctuations.
- The Telegram proxy closes stalled connections individually.
- Adaptive mode remembers settings for different networks.
- Quick access to favorite strategies in the menu bar.
- Weekly check statistics and diagnostic tips.
- Full strategy pack validation before updates.
- Improved handling of network errors in the engine.

- Fixed hangs when stopping zapret or changing strategies.
- If a new strategy fails to start, zapret restores the previous one.
- Independent YouTube, Discord and voice checks.
- A 24-hour chart and ZIP report export in the journal.
- Notification preferences for outages, recovery and updates.
- Automatic updates download in the active window and install on next launch.

## 1.0.6

- New colors and logo. Light and dark themes.
- Mark favorite strategies and test each one individually.
- Review past tests and compare results.
- Check YouTube video playback.
- Recheck services directly from the widget.
- Improved reconnection after sleep and network changes.
- Automatic selection now respects your manual strategy choice.
- Back up settings and restore the previous strategy pack.
- Improved diagnostics and reduced background activity on battery power.

## 1.0.5

- **The diagnostics see whether the interception works.** A line of its own: `tcpdump` counts packets
  with data on utun50 during a request. If the pf rules did not load, it shows at once instead of
  “no strategy works”.
- **The search is more precise.** The addresses of the test sites are pinned for the run (`--resolve`),
  and every strategy shows the breakdown: HTTP, Discord voice and TLS 1.2 separately — some providers
  cut only one TLS version.
- **A check report** — a button in the app and `zapret.sh check --report`: what was tried, what opened,
  the line without zapret and the runs before it.
- **“Works partially”.** When no strategy opens everything, the best of those that open a part of the
  sites is switched on.
- **Broader repair.** It stops an orphaned engine, installs the engine again when it crashes in a loop,
  frees the port of the Telegram proxy, turns off a dead system proxy by a button and flushes the DNS
  cache after sleep and a macOS update.
- **Your own strategies.** `zapret.sh custom` and a card in the app: a line of the engine's options
  checked before saving, import of a file, a link and a Windows .bat (translated to the native options).
- **Addresses in hosts.** `zapret.sh hosts fix` takes an address over DNS 1.1.1.1, checks that it serves
  the site and writes it into /etc/hosts between its own marks — against a provider's dead cache.
- **VPN.** The “Work while a VPN is on” setting (`zapret.sh vpn keep`) — for a split tunnel, when Russian
  sites go direct.
- **`zapret://` links** for Shortcuts: on, off, check, a site, a page.
- **Fewer password and "file access" prompts.** The app runs the installed `zapret.sh` in
  `/opt/zapret-macos` instead of the script in `~/Documents`, so macOS stops asking for access to
  the folder on every action.
- **The switches in Settings flip at once.** The switch used to snap back while the command was
  running. It now stays in the new position, and if the command failed or the password window was
  closed it returns and says what went wrong.
- **The journal is grouped by days:** Today, Yesterday, then dates. Days fold, every line shows its
  time.
- **Strategy lists fold**, your own strategies are a group of their own. The menu bar shows the name
  of the running strategy instead of a dash, and the DNS card keeps the provider, the check and the
  buttons on one line.

## 1.0.4

- Strategies of the Windows version start again: the fresh strategy pack was installed readable only by root
  while the engine runs unprivileged. The modes are fixed on use, and packs are built readable.
- “Restore version” after a manual install offers the version that was there before it, not an older one.
- The app updates by the button even when zapret’s files were updated before it.
- The update check retries through the GitHub API when a provider rewrites the redirect.

## 1.0.3

- 24 strategies from Flowseal’s Windows version with automatic updates.
- Fixed YouTube video loading with the new strategies. Settings now includes an experimental playback mode.
- Updated zapret2 to release connection memory earlier and handle Lua initialization scripts that return a value.
- Telegram recovers stalled connections.
- Simplified DNS selection.
- Added password-free log clearing.

## 1.0.2

- **Telegram** automatically tries a fallback route when TLS fails. Diagnostics show where the connection stopped.
- **DNS** adds MagicDNS and malw.link and checks the resolver after profile installation.
- **Menu bar** shows Telegram’s connection with a compact green checkmark.

## 1.0.1

- **Smart mode knows blocked sites in advance.** The community's list is refreshed on the Mac every day — such
  sites open from the first visit, and the engine notices new blocks at the second failure
- **YouTube video goes over QUIC, as the browser picks.** "YouTube video over TCP" is now off by default: turn
  it on if 4K stutters
- **An upload check.** The provider may freeze uploads to foreign sites the bypass hides along with the blocked
  ones — after ~16 KB. Checks notice it and say what to do
- **Telegram works again where the provider closed its addresses.** A recent macOS sends a big TLS hello, and
  some providers break such connections to Cloudflare — the proxy couldn't reach the relays. Now it talks to
  them in a way that gets through; Telegram's own encryption inside is unchanged
- **An honest Telegram status.** The proxy notes whether it reaches Telegram. When it doesn't, the app says so
  and offers Fix, autofix refreshes the relays and restarts the proxy, and Checks shows which ways are closed:
  Telegram's addresses, the relays, the data center
- **Telegram connects at once.** The proxy remembers the way it reached Telegram — after sleep, a new network or
  an update it goes that way right away, without waiting on closed addresses
- **A quick start of the adaptive strategy.** Right after an install, a reset or switching to the adaptive
  strategy, YouTube and Discord get a working trick within a minute — no waiting until the engine has seen
  enough failures

## 1.0.0

The first release of zapret for macOS as an app of its own, with its own engine.

- **The adaptive strategy.** A ladder of tricks in the engine itself: every site has its own trick, and on a
  break the site moves to the next one at once. Separate ladders for QUIC and Discord voice
- **Live choice.** The engine measures the speed the browser gets, tries other tricks on a share of
  connections and moves the site to a clearly faster one. Every group of YouTube's video servers has its own rung
- **It learns by itself.** Once a day the best trick goes first, and the generator replaces the bad ones with new ones
- **Smart mode.** Only sites that don't open without a bypass are handled; the engine sees the provider's
  resets and block pages in the incoming packets
- **Its own Telegram proxy** — no Python: Telegram's web servers, relays on Cloudflare, direct
- **Its own fake packets** — ClientHello, QUIC Initial and STUN are built from the project's sources
- **DNS for neural networks**, the "A site doesn't open?" check, the deep search, the game filter
- **The app**: home, strategies, the Adaptation page, sites, checks, journal, settings; the menu bar panel,
  a widget, ⌃⌥Z
- **It looks after itself**: autofix, fresh strategies every day, updates only with signed versions
