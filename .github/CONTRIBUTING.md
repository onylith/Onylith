# Contributing

Thank you for helping. The most useful thing at the moment: **try Onylith on another Mac and tell us how it went.** It has been tested on one iMac M4 only. Use the form "Result on my Mac".

## Reporting a problem

Use the form for problems. Leave out everything private: chats, the log, the API key and the names of your folders. Security problems go through [another way](SECURITY.md).

## Proposing a change

Onylith is source-available, not open source. You may change the code to prepare a proposal, and keep your version in a fork on GitHub for as long as the proposal needs it. With a proposal you allow the author to use it as part of Onylith: see section 6 of the [licence](../LICENSE).

1. For anything larger than a small repair, open an issue first. That saves you work if it does not fit.
2. Keep to one subject per proposal.
3. Do not copy code from other projects without saying so. Name the source and its licence.
4. Build and test: see [tests/README.md](../tests/README.md).

Two rules for the engine itself:

- **The same answers.** With the same settings and temperature 0, a change may not alter the text. If it has to, say so clearly.
- **Measured, not expected.** A change for speed needs figures from before and after, measured in turns on the same Mac.
