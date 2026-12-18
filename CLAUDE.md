# EOCAlert

Design and decisions live in the EOCAlert book; this repo's README covers setup.

- When `.gitignore` changes, update `.dockerignore` to match, using `**/` for patterns that apply in
  every folder (Docker matches a bare name only at the top level).
- Keep code short and readable for municipal developers, so the book can describe it. Don't add
  guards for rare cases: a one-line note or a warning is enough. Say when a file is growing.
