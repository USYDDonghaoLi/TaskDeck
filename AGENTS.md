# TaskDeck development

Ship macOS and Web together. For shared task, scheduling, focus, archive or reporting changes, implement the behavior in both clients in the same change. Update both READMEs, privacy notes when relevant, and the changelog. Document intentional platform differences. Keep native OS integrations native.

- Keep the Xcode project, packaging defaults and example release configuration on the same version and build. The web builder reads and verifies these values.
- Use synthetic fixtures. Exercise Swift and browser changes together with the checks in [docs/WEB.md](docs/WEB.md). Add regression cases for shared behavior and for both directions of any backup change.
- Rebuild the standalone trial after changes. Keep only `index.html` at the root of `outputs/TaskDeck-Web.zip` for [taskdeck.frostblast.cn](https://taskdeck.frostblast.cn/). The FrostBlast homepage and product page link to this subdomain. Keep the app out of the shared site and keep private deployment configuration outside this repository.
- A local build or Git push does not authorize a production website deployment, a DNS change, or a release. Keep public deployment separate from local testing.
- Only when the owner starts preparing a Mac App Store submission or planning commercialization, remind them to verify EdgeOne Makers’ current commercial-use terms, usage limits and costs for TaskDeck Web before release. Never upgrade to a paid plan automatically.
