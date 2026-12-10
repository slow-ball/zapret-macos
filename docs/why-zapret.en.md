# How it works and how it differs

The short version: zapret-macos is not a proxy. It puts itself inside the network of macOS and edits
the packets themselves, so it sees the traffic of any program, UDP included. Wrappers around a SOCKS
proxy (tpws, ByeDPI, ByeByeDPI and the apps built on them) cannot do that: a browser has to be told to
use the proxy, while games, Discord voice and QUIC are not.

## The path of a packet

```
a program (browser, Discord) → pf (route-to rule) → utun50 → the engine utunws → the physical interface
```

1. `run.sh` (launchd, `com.zapret-macos.nfqws`) brings up the utun and the pf rules in the anchor
   `com.apple/zapret-macos`: the outgoing traffic of the user's programs (not root) goes into the utun.
   The rule names the address of the physical interface, so a VPN tunnel's traffic is left alone.
2. `utunws` — our fork of nfqws for macOS — applies the strategy to TCP and UDP and sends the packets
   itself, over BPF, to the physical interface.
3. In smart mode the engine also reads the servers' answers: a reset or a redirect to a stub page puts
   the site on the found list and a trick is searched for it (see [ARCHITECTURE.md](../ARCHITECTURE.md)).

A SOCKS wrapper sits on the side: an app has to hand it its connection. Hence its limits — no UDP
(Discord voice, QUIC), no system programs, no games; and its advantages — no root and no pf, easy to
install on any system.

## What we measured

The checks inside zapret (`zapret.sh check --report`, `zapret.sh diag`) are not eyeballing:

- **The interception really sees data.** For the duration of a request the diagnostics count packets
  with the PSH flag on `utun50` with `tcpdump`. If the pf rules did not load, the tunnel is silent and
  every strategy looks broken — now it has a line of its own.
- **The same server for every strategy.** During a search the addresses of the test sites are pinned
  (`curl --resolve`): a provider's DNS answers differently on every request, and without pinning the
  strategies would be compared on different servers.
- **TLS 1.2 separately.** Some providers cut only one TLS version. The search checks the page with
  TLS 1.2 forced as well, and the report shows the breakdown: HTTP, Discord voice (STUN), TLS 1.2.
- **Partial success.** When no strategy opens everything, the best of those that open a part of the
  sites is taken: a working YouTube without voice beats nothing. That is a third outcome next to
  "works" and "does not work".
- **Speed from the first byte.** A slow start of a connection is not a slow transfer: `check` and the
  watchdog count bytes per second after the answer began, and the YouTube page has to arrive whole
  (a provider often lets the first ~16 KB through and stalls).

One observation worth knowing: our pf rules go `no state`, so the returning traffic does not go into the
tunnel, and `tcpdump -i utun50` shows only the outgoing packets with data. That is enough — the engine
sees exactly what it has to change. Projects that route traffic differently use `keep state`; we don't
need it.

## Honest limits

- macOS only: it uses pf, utun and BPF. iOS and Windows are other tools.
- Root is needed to install and for pf; the app installs a sudo rule only for its own commands.
- QUIC speed is not measured (macOS curl has no QUIC): video over QUIC lives on the ladder of the
  adaptive strategy, while TCP speed is measured.
- An address in `/etc/hosts` (`zapret.sh hosts`) is a crutch: CDN addresses change, so every address is
  checked for "does it serve the site right now" and can be dropped with one command.
- A full VPN takes the traffic: the pf rules name the physical interface and don't look into the tunnel.
  For a split-tunnel VPN (Russian sites direct) there is `zapret.sh vpn keep`.

## How else it differs

| | zapret-macos | SOCKS wrappers (tpws, ByeDPI) |
|---|---|---|
| TCP sites | yes | yes |
| QUIC (YouTube video over UDP) | yes | no |
| Discord voice (UDP) | yes | no |
| Games (UDP, ports 1024–65535) | yes, the game filter | no |
| Root needed | yes (pf) | no |
| Barrier to entry | install the .dmg, menu and app | run a proxy, configure an app |
| Where it lives | macOS | anywhere there is a proxy |

About "smart mode": it handles only what is really blocked (known blockages, failures it found and your
own list). The "all sites" mode is simpler, but a trick on a site that is not blocked sometimes stalls
uploads to foreign hosting — the diagnostics check that and the fix is to switch to smart mode.
