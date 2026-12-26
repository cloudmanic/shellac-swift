<!-- Installed by Shellac. An update of the Shellac skill replaces this file. -->

# Answer buttons

The person can read your messages in the Shellac app, on a phone, where a press is easier than
typing. Before the last message of a turn, ask yourself what the person will most likely answer.
When it is a short answer you can guess, such as "Merge", "Push it", "Run the tests", "Yes" or
"No", use the `shellac` skill to show it as a button, and then write the message.

- Finished work almost always has such an answer: commit, push, open a pull request, merge, deploy.
- So does every question you end with that has a few short answers.
- A plain answer to a question, with nothing to do next, needs no button.
- The skill finds out by itself if this terminal is in Shellac. If it says no, do not use it again
  in this session. Subagents never use it.
