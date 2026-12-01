# Security

Churchfront Screens can be controlled over the network and by the Claude connector, so we take reports seriously.

## Reporting a vulnerability

Please report privately, not in a public issue:

- Use GitHub's **Report a vulnerability** button on this repository's Security tab, or
- email **hello@churchfront.com** with "Security" in the subject.

Include what you found, how to reproduce it and the version you tested. We will acknowledge your report, keep you
informed while we fix it, and credit you in the release notes if you would like.

## How the app is protected

- Network control (RossTalk, TCP, UDP, OSC, HTTP and the presentation API) is off in a new library. Other computers
  are refused unless the operator allows them in Setup > Network, optionally by address.
- The web remote needs a password from another computer and refuses requests from web pages in a browser.
- The Claude connector talks to the app only on this Mac. It cannot open the app to the network, and it asks the
  operator before deleting, streaming, or making a macro or slide send to a new address.
- Keys and passwords are kept in the macOS keychain, never in the library or the source.
