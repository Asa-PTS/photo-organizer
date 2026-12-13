# Photo Organizer

An iPhone app that finds duplicate and similar photos and videos, proposes which to keep, and organises media into
existing and suggested albums. All analysis runs on the phone with Apple's Vision framework.

Design doc: see the "Photo Organizer design" doc in the project.

## Layout

| Path | What | Tested where |
| --- | --- | --- |
| `Sources/PhotoOrganizerCore` | Pure-Swift engine: perceptual hashing, BK-tree, duplicate grouping, quality scoring, keep-top-3 rule, event clustering, album suggestions, incremental updates | `swift test` on Linux and macOS |
| `Tests/PhotoOrganizerCoreTests` | 40 unit tests for the engine | |
| `App/PhotoOrganizer` | iOS app: PhotoKit access, Vision analysis, background scans, SwiftUI review screens | Needs Xcode (GitHub Actions `build-app` job) |
| `App/project.yml` | XcodeGen spec that generates the Xcode project | |

## Rules the app follows

- Groups of 2 to 5 similar items keep the best 1. Groups of more than 5 keep the best 3 and are flagged for review.
- Exact copies keep 1, whatever the group size. Favourites are always kept.
- Nothing is deleted or filed without a tap. Deletion also shows the iOS confirmation prompt and items go to
  Recently Deleted for 30 days.

## Running the tests

```sh
swift test                     # macOS with Xcode or Swift installed, or Linux
docker run --rm -v "$PWD":/src -w /src swift:6.1-noble swift test   # anywhere with Docker
```

## Building the app

With a Mac: `brew install xcodegen`, then `cd App && xcodegen && open PhotoOrganizer.xcodeproj`, choose your
Apple ID under Signing, and run on your iPhone.

Without a Mac: run the **CI** workflow from the Actions tab (Run workflow). The `build-app` job produces an unsigned
`.ipa` artifact. Install it from Windows or a Mac with a sideloading tool such as Sideloadly using a free Apple ID.
Apps signed with a free Apple ID stop opening after 7 days and must be reinstalled; a paid Apple Developer account
($99/year) removes that limit.
