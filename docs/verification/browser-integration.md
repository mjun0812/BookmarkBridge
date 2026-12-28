# Initial Safari and Chrome Integration Checks

[Japanese](browser-integration_ja.md)

The initial technical verification on November 19, 2026 (JST) covered Safari reads and permissions, and communication between a Chrome Manifest V3 extension and a Swift Native Messaging host.
For the current app, see [Development and testing](../development.md#tests).

| Component | Test environment                                                     |
| --------- | -------------------------------------------------------------------- |
| Mac       | Apple Silicon, macOS 27.2.1 (26B131)                                 |
| Safari    | 27.2                                                                 |
| Chrome    | Chrome for Testing 157.0.8103.79 with a temporary signed-out profile |
| Swift     | Swift 6.4.2, Xcode 27.2 (27B52)                                      |

## Safari reads and permissions

In this environment, `~/Library/Safari/Bookmarks.plist` was a version 1 binary plist. It contained 11 folders and 166 bookmarks, with a maximum depth of 4 counting the root as depth 0.
The reader preserved the order of the `Children` arrays. Each item had a `WebBookmarkUUID`.
Bookmark titles came from `URIDictionary.title` and URLs from `URLString`. Empty folders sometimes omitted `Children`, and some bookmarks were directly under the root.

The reader excluded `WebBookmarkTypeProxy` history references and descendants of `com.apple.ReadingList`. It counted unknown item types and returned an error when a known item lacked a required field or the input was invalid as a plist.
Three consecutive reads of the live file returned the same counts, and the file's SHA-256 was identical before and after.

| How the reader was launched                | Bundled sample | Live file                                                          |
| ------------------------------------------ | -------------- | ------------------------------------------------------------------ |
| CLI from WezTerm with Full Disk Access     | Read succeeded | Read succeeded                                                     |
| New ad hoc-signed app via LaunchServices   | Read succeeded | `NSCocoaErrorDomain 257` (underlying error `NSPOSIXErrorDomain 1`) |
| Ad hoc-signed app with App Sandbox enabled | Read succeeded | Denied with the same error                                         |

WezTerm had Full Disk Access. The test app without App Sandbox had no grant. The test left privacy settings as they were and did not verify what would happen if the app received a grant.
Safari uses a private plist format, so each supported macOS and Safari combination requires verification. [Apple's Privacy & Security settings](https://support.apple.com/guide/mac-help/mchl211c911f/mac), [Apple's App Sandbox documentation](https://developer.apple.com/documentation/security/app-sandbox)

## Chrome extension and Native Messaging

The MV3 service worker sent a ping to the Swift host through `chrome.runtime.sendNativeMessage()` and received a pong. It then sent the tree from `chrome.bookmarks.getTree()`. The host echoed the request ID and origin and returned the node count and the SHA-256 of the JSON body.
Three successful reads returned identical trees, including order. The sample contained eight nodes and three bookmarks, preserving the same URL under distinct IDs in separate folders. All bookmarks in this profile had `syncing` set to `false`. [Chrome Bookmarks API](https://developer.chrome.com/docs/extensions/reference/api/bookmarks)

Chrome reported that the host was missing when its manifest was absent. It denied a connection when `allowed_origins` listed a different extension ID, and accepted the connection once the correct ID was listed.
The public key in `manifest.json` fixed the development extension ID at `hgimejephbekmgjfehlmgafofnamihog`. The host received a four-byte length in native byte order followed by UTF-8 JSON and replied on standard output using the same format. Its summary contained counts and the hash. [Chrome Native Messaging](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging), [Manifest key for keeping a consistent extension ID](https://developer.chrome.com/docs/extensions/reference/manifest/key)

The test seeded bookmarks only in a temporary Chrome for Testing profile. The extension itself was read-only and host registration was temporary.

## Sample data

- [Synthetic Safari plist](../../macos/Tests/Fixtures/safari-sample.plist) uses fictional titles, URLs, and IDs to reproduce the observed hierarchy and fields. It includes an empty folder, a link directly under the root, duplicate URLs, a history proxy, and the Reading List.
- [Chrome test tree](../../macos/Tests/Fixtures/chrome-get-tree.json) uses English titles and test URLs in a tree captured by the MV3 extension from a temporary profile. It includes Chrome's IDs, order, and storage flags.
