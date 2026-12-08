# Plannotator plugin

Shows the plan review [Plannotator](https://github.com/backnotprop/plannotator) has open on the host, in a tab,
reachable from the phone over Tailscale. Based on Plannotator's README (not run on a host yet; see "Not verified").

## How it works

Plannotator opens its review UI from the agent's plan-mode hook, as a small web server that lives while the agent waits
for the decision. Locally it picks a random port; in **remote mode** it uses a fixed port (default `19432`) and listens on
every interface (`0.0.0.0`), so the host's Tailscale address reaches it. The tab's `run` (`plannotator.mjs`) checks that
port. Review open: it prints `http://<tailscale ip>:<port>/` and the app shows that page. No review open: it exits 1
with "No plan review is open", which the tab shows.

## What the person sets on the host

1. Install Plannotator and its Claude Code hook (`/plugin marketplace add backnotprop/plannotator`, then
   `/plugin install plannotator@plannotator`, or the installer in its README).
2. In the environment of the agents' shells (where Claude Code runs):
   ```sh
   export PLANNOTATOR_REMOTE=1      # fixed port, no local browser
   export PLANNOTATOR_PORT=19432    # optional; 19432 is the default in remote mode
   ```
3. If `PLANNOTATOR_PORT` is not 19432, it must also be set in the login shell the app's SSH runs in (the tab reads it).
4. `tailscale` on the host's PATH, so the tab can print the host's Tailscale address. Without it the tab prints
   `http://{address}:<port>/` and relies on the app to fill in the address.

## Limits and risks

- **No login.** Plannotator's remote mode has none: anyone who can reach the port can use the review. Keep the port
  closed to networks you don't trust (Tailscale ACLs, or a firewall rule that allows only `tailscale0`).
- **One review at a time.** The port is fixed, so a second plan review waits for or collides with the first.
- The page is plain HTTP over the tailnet.

## Not verified

Plannotator was not installed on any machine available to the author. Check on a real host: the review page loads from
the phone, the port closes after the decision, and the env vars above are what the hook actually sees.

## Test locally

```sh
cd plugins/plannotator && node plannotator.mjs --self-test
cd plugins/plannotator && sh -c 'node plannotator.mjs'     # exit 1 and the message when nothing listens
```
