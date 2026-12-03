# Leafhour platform entry points

The public beta route offers Web, iPhone and iPad, and macOS in one platform section. The companion links explain how to connect a reading agent and how to run a local instance. TestFlight is available as a secondary iOS action when a public invitation URL is configured.

- Apple returned the live Leafhour listing through its storefront-neutral link and the US storefront. The mainland China storefront returned 404. The section includes a regional availability note. [App Store](https://apps.apple.com/app/leafhour/id6828101923)
- The Leafhour TestFlight invitation displayed the join instructions. The Mac link leads to the native client’s build instructions. The GitHub release list held no public installer. [TestFlight](https://testflight.apple.com/join/b5vYwr4Z) · [Mac build instructions](https://github.com/getyak/leafhour/tree/main/apps/macos#build-and-run)
- Local Chrome verified the `#downloads` anchor, rendered desktop at 1,440 px and mobile at 390 and 320 px, and checked dark appearance at 390 px. Web library, anonymous trial and MCP navigation reached their intended routes. English, Traditional Chinese and Japanese rendered at 744 px with their own link locales.
- The hosted Web build and seven focused beta channel and route tests passed on Node 22. The tests cover the localized routes, rendering without an account and the availability of the regular platform links when there is no TestFlight invitation.
