---
name: shellac
description: Shows answer buttons, such as Merge or Yes and No, to the person in the Shellac app. Use it before the last message of a turn that ends with a question or an obvious next step, when HC_TERMINAL_ID is set. One press sends the button's text back as the person's next message, from their phone or their Mac. It does nothing outside Shellac.
allowed-tools: Bash(sh "${CLAUDE_SKILL_DIR}/buttons.sh" *) Bash(sh "${CLAUDE_SKILL_DIR}/buttons.sh")
metadata:
  version: "1.0.0"
---

<!-- Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved. Date: 2026-12-26 -->

# Shellac

Shellac is a Mac, iPhone and iPad app that shows your terminal. This skill lets you use what
the app adds to a plain terminal.

You are in Shellac when `HC_TERMINAL_ID` is set and the terminal has the label `shellac.pane`.
The script checks both. When it says that the terminal is not in Shellac, do not use this
skill again in this session.

## Answer buttons

Offer buttons when you can guess what the person will say next:

```sh
sh "${CLAUDE_SKILL_DIR}/buttons.sh" "Merge" "Not yet"
```

A press sends the button's text to you as the person's next message, as if they typed it.

- **When:** you finished work that has an obvious next step, or your message ends with a
  question that has a few short answers. Most turns need no buttons.
- **Order:** run the script as your last tool call, then write your message. The buttons show
  when your turn ends.
- **Say it in the message too.** The person can read your message where no buttons show, so
  the question and the choices must make sense without them.
- **Limits:** 4 buttons at most, with 30 letters at most in each. Put the answer you
  recommend first, because it stands out.
- **Texts:** write what the person would type: "Merge", "Run the tests", "Yes", "No". The text
  must be clear by itself, because it is all that you get back.
- **Not with a question tool.** Shellac cannot send a button while a question or a permission
  prompt is open in the terminal. Ask in your message and end your turn.
- **Only the main agent** sets buttons. A subagent must not.

A press is the person's answer to what you asked, and to nothing more. For something that
cannot be undone, name it on the button: "Delete the branch", not "OK".

### Take the buttons away

Shellac removes the buttons when the person presses one, sends a message, or a new turn
starts. Remove them yourself when they stop making sense before that:

```sh
sh "${CLAUDE_SKILL_DIR}/buttons.sh"
```

Each run replaces the buttons that were there.
