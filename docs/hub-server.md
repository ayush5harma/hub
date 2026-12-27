# Setting up a hub

A hub is a small server that **you** run. It asks Claude to read text and web pages for the app. Hub works
without one: [the README's table](../README.md#with-and-without-a-hub) says what each side does.

The server is not in this repository. It is the `bridge/` part of
[claude-for-safari](https://github.com/ayush5harma/claude-for-safari). Its
[HOSTING.md](https://github.com/ayush5harma/claude-for-safari/blob/main/HOSTING.md) and
[docs/APP-JOBS.md](https://github.com/ayush5harma/claude-for-safari/blob/main/docs/APP-JOBS.md) are the
reference; this page is the short route, read from them on 2026-12-27. **It was not run while writing this
page.**

## What it costs

- **A place to run it.** The route below is Heroku with a Basic dyno, about 7 US dollars a month (the figure in
  HOSTING.md). HOSTING.md also has a route for a server of your own with your own domain.
- **Your own Claude access.** Every request to the hub is work billed or counted against your Claude plan. The
  hub caps it at 60 model runs an hour and 200 a day unless you change that.

Heroku has no spending limit of its own. `hosting/credit-guard.mjs` in that repository stops the dynos before a
prepaid credit runs out, if you schedule it.

## Deploy an app-only hub on Heroku

"App-only" serves the Hub app and nothing else: no browser bridge and no chat panel.

You need a Heroku account with billing set up, the Heroku CLI, and Claude Code (for `claude setup-token`).

```sh
git clone https://github.com/ayush5harma/claude-for-safari.git
cd claude-for-safari
heroku login
claude setup-token                      # prints a token; copy it from a wide terminal, so it is not cut
read -rs CLAUDE_CODE_OAUTH_TOKEN && export CLAUDE_CODE_OAUTH_TOKEN   # paste it; it stays off the command line
BRIDGE_APP_TIME_ZONE=Europe/Lisbon \
BRIDGE_APP_FETCH_DOMAINS=www.example-bank.com \
  bash hosting/deploy-heroku.sh --app-only <a-name-for-your-app>
heroku config:get BRIDGE_APP_TOKEN -a <a-name-for-your-app>
```

Put your own time zone and hosts in. The script makes the app, mints the token, starts the dyno and checks it
over https. It prints the hub's address.

## What each job needs

A job whose list of hosts is not set is refused, or answers without the web.

| Variable | Without it |
| --- | --- |
| `BRIDGE_APP_FETCH_DOMAINS`: hosts that card and loan terms may be read from | terms checks are refused |
| `BRIDGE_APP_RATE_DOMAINS`: the central bank's and your lender's hosts | loan rate checks are refused |
| `BRIDGE_APP_JOB_DOMAINS`: job sites (APP-JOBS.md recommends a list) | job searches are refused |
| `BRIDGE_APP_SHOP_DOMAINS`: retail sites | shopping prices come back marked unverified |

Re-run the script with a variable in front to add it; it keeps the token and whatever you do not give it.

## Connect the app

In Hub: **Settings > Hub connection**, enter the hub's `https://` address and the token, and save. The token is
`BRIDGE_APP_TOKEN`: it opens only the app routes. Both are kept in the app's Keychain on that phone. Hub accepts
https addresses only.

## Change or remove it

- **New token:** change `BRIDGE_APP_TOKEN` in Heroku (Settings > Config Vars), then in the app.
- **Stop paying:** `heroku apps:destroy -a <your app>`, then in Hub **Settings > Hub connection > Remove the hub
  settings**.

What is sent to a hub, and what it keeps, is in [PRIVACY.md](../PRIVACY.md).
