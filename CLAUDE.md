# EOCAlert

Design and decisions live in the EOCAlert book; this repo's README covers setup.

- When `.gitignore` changes, update `.dockerignore` to match, using `**/` for patterns that apply in
  every folder (Docker matches a bare name only at the top level).
- Keep code short and readable for municipal developers, so the book can describe it. Don't add
  guards for rare cases: a one-line note or a warning is enough. Say when a file is growing.
- Make customizing easy, second only to simplicity: a municipality changes settings and adds
  features without editing core files, so it can pull new EOCAlert versions without conflicts. If
  a change would force such an edit, add a setting or an extension point instead.
- In shell scripts, put a short comment above each command that takes options, one line per option,
  so developers new to the tool can follow it. Understandability matters more than fewer lines.
- Each cloud's folder stands alone, with its own `_common.sh`: don't move that code to a shared
  file. When you change one copy, make the same change in all of them. Only `load_settings` differs.
- Name a cloud setting after that cloud's own word for it (`PROJECT_ID`, `SECURITY_GROUP`,
  `desired_count`), so people can search for it in its documentation. A comment says what it means.
- Name on/off settings and variables for what happens when they're true: `running`, not `paused` or
  `is_not_running`. They're quicker to understand.
