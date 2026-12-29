# How it works

## A model that does not fit

Qwen4 35B takes 31.6 GB on the disk, and an iMac with 16 GB can give a program about 12 GB. Yet it runs, because Qwen4 is a *mixture of experts*: each of its 40 layers has 256 experts, small networks of which only a few take part for each token.

- What is always needed stays in memory.
- The rest of the memory is filled with the experts that were used most in the last moments. One that has not been needed for a while makes room for a new one.
- An expert that is missing is read from the SSD at the moment it is needed.

Gemma 4 26B and Mistral 5 Nano 95B work the same way. Ornith 1.5 9B has no experts and fits in memory completely.

## Where the time goes

When an expert is missing, the graphics chip has to wait for the SSD. Most of the work on this engine went into making that wait shorter:

- **Reading ahead.** The engine predicts which experts the next layer will ask for, so that reading them can start earlier. For Qwen4 a small learned table does this, for Gemma and Mistral a part of the model itself.
- **Going on.** While missing experts are on their way, Qwen4 and Mistral already compute with those that are there.
- **Lending memory.** The memory reserved for a long chat is empty at the start. Until the chat needs it, Qwen4 keeps extra experts there.

The dashboard (`./onylith server qwen4 --dashboard`) shows how much of each token is computing and how much is waiting.

## Guessing ahead

A small draft model guesses the next few tokens, and the large model checks them all in one go. Right guesses are kept, a wrong one is replaced by the token of the large model. So the text is the one the large model would have written by itself: with the same settings and temperature 0 it does not change. That is also why some texts go much faster than others: code and lists are easier to guess than a story.

The fast mode of Mistral is an exception: it skips experts that matter little and are not in memory, and that does change the answers.

## Not reading twice

Reading a long text takes time. Therefore the engine saves what it has read, on the SSD. A follow-up question only reads what is new, also after a restart.

With Qwen4 there are *restart points* too: places inside a text of more than about 2,000 tokens from which it can go on. A second question about the same document then only reads the end. On a text of 4,700 tokens that made the second question start after 1.3 instead of 11.9 seconds. With a long system prompt, or when only the first part of the texts is the same, it works from the third question on.

Every turn of a chat is saved, but only what is new is written. The new file starts as a copy that macOS makes without copying: both files point to the same place on the SSD, and only the blocks that differ are written (this needs APFS, the normal file system of a Mac). With Qwen4 a turn then costs about 90 MB plus 21 KB for every new token, instead of the whole chat again. After a long new text, each restart point adds some 80 MB.

What is saved holds the contents of your chats. [Where it is and how to delete it](MANUAL.md#what-is-stored-on-your-disk).

## Smaller numbers

Most models were released with 16 bits per number. Here most numbers are rounded to 4 bits, and some to 8 where it matters more. That makes a model almost four times as small, and its answers a little different from those of the original. Mistral is different: its experts were already released in 4 bits and are used as they are.

## What is in the code

| Folder | What |
| --- | --- |
| `src/` | the engine: C++ and Metal, with the server and the dashboard |
| `onylith` | the launcher for the terminal |
| `app/` | the app for the Mac, in Swift |
| `tools/` | getting and converting models |
| `tests/` | a part of the tests |

Ideas and parts that come from others are in [THIRD_PARTY.md](../THIRD_PARTY.md).
