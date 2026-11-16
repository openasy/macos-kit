# macos-kit design decisions

Decisions about how the Mac library is built: colours, shared data and signing.

The decisions every OpenAsy product follows (security, licences, versions, languages, themes and more) are kept with
the site, in [openasy.github.io `docs/decisions`](https://github.com/openasy/openasy.github.io/tree/main/docs/decisions),
and are referred to here as "platform decision NNNN". The web library's own decisions are in
[openasy/ui `docs/decisions`](https://github.com/openasy/ui/tree/main/docs/decisions) ("UI NNNN").

Each record has a **Decision** status (`Proposed`, `Accepted`, `Superseded by NNNN`) and an **Implementation** status
(`Not started`, `In progress`, `Implemented`) with **Where** naming what ships it.

| # | Decision | Area | Decision status | Implementation |
| --- | --- | --- | --- | --- |
| 0001 | [Mac colours are generated from the web tokens](./0001-colours-from-web-tokens.md) | Styling | Proposed | Implemented |
| 0002 | [Mac apps that work on the same databases share one connection list](./0002-shared-connections.md) | Data | Proposed | Implemented |
| 0003 | [Local builds sign themselves ad hoc](./0003-local-ad-hoc-signing.md) | Engineering | Proposed | Implemented |

To propose a change, open a pull request that adds a record or changes the status of an existing one.
