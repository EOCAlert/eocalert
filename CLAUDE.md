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
