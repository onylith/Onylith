# Security

**Do not report a security problem in a public issue.** Use [Report a vulnerability](https://github.com/onylith/Onylith/security/advisories/new) on the Security tab. Only the author can read it.

Tell us what happens, how to repeat it, and which version you use (`./onylith version`). Leave out your chats and your API key.

Only the latest version gets repairs.

## Good to know

- The server listens on this Mac only, unless you start it with `--network`. Then every computer on the network can reach it, and the API key is needed.
- With `--network`, the key and the chats travel over the network unencrypted. Use it only on a network you trust.
- Saved prompts and logs hold the contents of your chats. Only your user account can read them.
- That a model gives a harmful or wrong answer is not a security problem in Onylith: the models are uncensored.
