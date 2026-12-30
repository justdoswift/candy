This is a Blood package for the Candy desktop client.

Run `blood guide` for syntax/laws, `blood guide std` for typed stdlib signatures, and
`blood guide list` for all topics. Run `blood check` and `blood test` after edits.

UI is zrowui (`blood pkg add github:StringNick/zrowui@latest --name zrowui_ui --path pkg/zrowui_ui --caps Clock,Env,Fs,Random,Scheduler,Stdio --allow-ffi`).
Agent backend is the `sweetest` repo's `serve --stdio` protocol; see docs/PLAN.md.
All tests must isolate data dirs to temp dirs; never touch real user data.
