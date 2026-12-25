# fshare: notes for agents

This is the iOS app of fshare. **It also has a website and an Android version. When you change something here, do not forget to make the same change there.**

| Folder | What it is | Repo |
|---|---|---|
| `../fshare-web` | website (the fshare web page and server) | https://github.com/hifebriansyah/fshare-web |
| `../fshare-android` | Android app (Kotlin, Jetpack Compose) | https://github.com/hifebriansyah/fshare-android |

- Nothing is shared by code: each project has its own copy, so every change has to be made by hand in each one.
- Keep the same in all three: the server API (`src/main.rs` in the website project), the kinds of previews, the texts, and the colours.
- A change that only concerns this platform (a build setting, a platform bug) stays here. Say so when you finish.
- If you cannot change or test another version now, tell the user which one is behind and what is missing.
- Each project is its own git repo: commit in each one, and keep each `README.md` current.
