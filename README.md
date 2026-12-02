# YKOCFramework

[![Version](https://img.shields.io/cocoapods/v/YKOCFramework.svg?style=flat)](https://cocoapods.org/pods/YKOCFramework)
[![License](https://img.shields.io/cocoapods/l/YKOCFramework.svg?style=flat)](https://cocoapods.org/pods/YKOCFramework)
[![Platform](https://img.shields.io/cocoapods/p/YKOCFramework.svg?style=flat)](https://cocoapods.org/pods/YKOCFramework)

YKOCFramework reads a server-encrypted local configuration, publishes plaintext app
credentials for external readers, and provides logging and configuration access through
a single `YKFramework` facade. Starting in 1.4.0 it also writes an encrypted,
append-only local event log (the "dig" sink) for the host to read and upload. It
performs **no network requests** and exposes **no encryption, key, or path APIs**.

This repository distributes the prebuilt
`XCFramework/YKOCFramework.xcframework`; the source project is maintained separately.

## Requirements

- iOS 15.0 or later.
- A host that can link Swift; AES-256-GCM is implemented with CryptoKit.
- With Swift Package Manager, the bundled binary was built with Xcode 27 / Swift 6.4;
  importing it from Swift requires a compiler at least as new.

## Installation

### CocoaPods

```ruby
platform :ios, '15.0'
use_frameworks!
pod 'YKOCFramework'
```

### Swift Package Manager

1.4.1 is the first release that supports Swift Package Manager:

```swift
dependencies: [
    .package(url: "https://github.com/yykedward/YKOCFramework.git", from: "1.4.1")
]
```

Add the product to your target:

```swift
.product(name: "YKOCFramework", package: "YKOCFramework")
```

Objective-C:

```objc
#import <YKOCFramework/YKFramework.h>
```

Swift:

```swift
import YKOCFramework
```

## Fixed file locations

The framework creates this directory and never changes the locations. External code
must construct these paths itself; there are no path accessor APIs.

```text
Library/Application Support/YKFramework/
├── online_config.yk   # project writes the server-issued token here
├── app_config.json    # plaintext app_key, app_secret, public_key, key_id, updated_at
└── dig/
    ├── dig_current.jsonl                        # being appended; host must not read or delete
    └── dig_<encodedAppKey>_<sealedAtMs>.jsonl   # sealed; host reads, uploads, deletes
```

Do not create or clean the directory from external code. After `setAppKey` completes
with `success == YES`, `app_config.json` is complete and atomic. If a file is not ready,
treat it as "not yet available" and retry. Do not fall back to plaintext configuration
or an embedded key.

`app_config.json` is standard UTF-8 JSON with exactly these fields:

```json
{
  "app_key": "<server-assigned>",
  "app_secret": "<Base64(X.509 SPKI DER) RSA-2048 host public key>",
  "public_key": "<Base64(X.509 SPKI DER)>",
  "key_id": "<16 lowercase hex characters>",
  "updated_at": 1700000000000
}
```

`public_key` is the Base64 of a 294-byte RSA-2048 SubjectPublicKeyInfo DER.
`app_secret` is the Base64 of a 294-byte RSA-2048 SubjectPublicKeyInfo DER holding the
host's public key (its private key stays on the server); it is the key that encrypts
outbound dig events, not a secret credential.
`app_key` and `app_secret` are **plaintext** by explicit design: anyone who can read the
app sandbox can read them. Never store private keys, AES keys, or third-party
high-value credentials in this file.

## Initialization

```objc
[YKFramework setAppKey:@"demo-app-key"
             appSecret:@"demo-app-secret"
            completion:^(BOOL success) {
    // Runs once on the main queue. app_config.json and the device key are ready
    // when success is YES. Initialization does not load online_config.yk.
}];
```

The two-argument `setAppKey:appSecret:` is equivalent to passing a nil completion.
Initialization validates the inputs, ensures the device RSA-2048 key exists, and
atomically writes `app_config.json`. Nil or empty credentials fail without writing a
file.

## Requesting and applying online configuration

1. After initialization succeeds, read `app_config.json` and take `public_key`.
2. Generate a random 128-bit nonce; send `public_key`, Base64 `nonce`, and a Unix
   epoch-millisecond `timestamp` to your server.
3. The server verifies the timestamp window, echoes the nonce, generates a fresh
   32-byte AES key and 12-byte AES-GCM nonce, encrypts the JSON configuration, wraps
   the AES key with RSA-OAEP, and returns the 5-segment token.
4. Write that token unchanged to `Library/Application Support/YKFramework/online_config.yk`.
5. Call `prepareWithCompletion:`; then read `allConfig` or `configForKey:`.

```objc
[YKFramework prepareWithCompletion:^(BOOL success) {
    NSDictionary *config = [YKFramework allConfig];
    NSString *value = [YKFramework configForKey:@"feature"];
}];
```

Timestamps only reduce stale requests; they are not authentication. Request
authenticity depends on TLS (certificate pinning or mTLS is the host's decision). The
nonce binds the response to the request but is not stored in the token. The framework
does not verify a server signature, so a party that has the device public key and can
write the app sandbox can forge a configuration. This release does not prevent
replay, jailbreak key extraction, or runtime hooking.

## Encrypted dig sink (1.4.0)

`addDigWithLabel:message:` accepts an event on any thread; the calling thread performs
no file I/O, encryption, or JSON serialization. Events are buffered in memory and
written as encrypted batches; the framework never uploads and never writes plaintext
to disk.

### Public API

```objc
+ (void)addDigWithLabel:(nullable NSString *)label
                message:(nullable NSString *)message;
+ (unsigned long long)currentDigFileSize;
+ (void)sealDigWithCompletion:(nullable void (^)(BOOL success))completion;
+ (YKDigStatus)digStatus;
+ (NSUInteger)digDroppedEventCount;
```

- `addDigWithLabel:message:` — record one event asynchronously. `nil` is treated as
  the empty string; an event whose `label + message` exceeds 2 MiB (2,097,152 bytes)
  of UTF-8 is dropped whole and counted. During `Preparing` events only enter the
  in-memory pending queue and are flushed after activation.
- `currentDigFileSize` — synchronous `stat` of `dig_current.jsonl`; it never creates
  the directory or file. Returns 0 when the file is absent, unreadable, or protected.
  A return of 0 is ambiguous ("no events" vs "events buffered but not yet flushed");
  use `digStatus` to tell them apart.
- `sealDigWithCompletion:` — flush and seal the current file, then call back once on
  the main queue. `success == YES` iff every event received before the call is either
  persisted (in the current or a sealed file) or explicitly dropped and counted.
- `digStatus` — thread-safe read-only snapshot of `YKDigStatus`.
- `digDroppedEventCount` — monotonic count of events dropped this process because of
  not-configured, invalid key, over-limit, queue overflow, or encryption failure.

`YKDigStatus` values:

| Value | Meaning |
|---|---|
| `NotConfigured` (0) | no non-empty `setAppKey` yet; `addDig` drops and counts |
| `Ready` (1) | can receive and write |
| `InvalidKey` (2) | the last `app_secret` is not a valid RSA-2048 SPKI, or equals `public_key` |
| `WriteFailed` (3) | a valid key is ready but the most recent flush/seal/recovery failed; retried with backoff |
| `Preparing` (4) | `setAppKey` received credentials but activation has not finished; `addDig` is buffered in memory only |

### Files

```text
Library/Application Support/YKFramework/dig/
├── dig_current.jsonl                # being appended; host must not read, rename, or delete
└── dig_<encodedAppKey>_<sealedAtMs>.jsonl   # sealed; host reads, uploads, deletes
```

The host uploads only sealed files as ciphertext and never decrypts on the client.
`<encodedAppKey>` percent-encodes the UTF-8 bytes of `app_key` (`A-Z a-z 0-9 - _` kept,
every other byte as `%XX`); if longer than 128 characters it becomes
`h-<first 32 hex of SHA-256(app_key)>`. `<sealedAtMs>` is strictly monotonic.

### Encryption format

Each flush produces one or more batches — one per 1 MiB of raw events — each with its
own random 32-byte AES-256-GCM key and plaintext batch header. Every batch, including
a later flush into the same `dig_current.jsonl`, opens with its own header. The header
contains `kind`, `v`, `alg`, `app_key`, `kid`, `bid`, `w`; each record contains `n`
(12-byte nonce) and `c` (ciphertext + 16-byte tag). The AES key is wrapped with
RSA-OAEP-SHA256 (MGF1-SHA256, empty label) under the host public key and stored in `w`.

- AAD is UTF-8 `YKFramework/dig/v1`.
- `alg` is `RSA-OAEP-SHA256+A256GCM`.
- `kid` = SHA-256(host SPKI DER)[0..8], rendered as 16 lowercase hex characters.
- Event fields (`label`, `message`, `device_id`, device info) are always encrypted.

The server decrypts each batch by looking up the private key for the header's `kid`
and must keep historical host private keys: key rotation seals files under different
`kid`s.

### Two key pairs

| Pair | Field | Purpose | Identifier |
|---|---|---|---|
| Device RSA-2048 | `public_key` | decrypt inbound `online_config` | `key_id` |
| Host RSA-2048 | `app_secret` | encrypt outbound dig batches | `kid` |

The two pairs are unrelated and must not be mixed. The host private key lives only on
the server; the SDK holds only the public SPKI. `setAppKey` rejects an `app_secret`
that equals `public_key` by setting `InvalidKey`.

### Plaintext, sealing, and volume

- Plaintext exists only in memory. `dig/` contains only batch headers and ciphertext;
  event contents and `device_id` are never logged and never written in plaintext.
- `sealDigWithCompletion:` never deletes data it could not read: an unreadable current
  file, or one that startup recovery has not repaired yet, makes the seal return `NO`
  and leaves the file in place.
- Background entry flushes (drains) pending events but never seals. There is no idle
  seal timer; `sealDigWithCompletion:` is the only way to produce a sub-20 MiB file on
  demand.
- Retention: a single file is limited to 20 MiB (20,971,520 bytes) and at most 20
  sealed files are kept, oldest first. The encryption envelope reduces the effective
  plaintext capacity below 20 MiB per file.

## Binary distribution

The pod vendors `XCFramework/YKOCFramework.xcframework`, built for iOS device (arm64)
and simulator (arm64 + x86_64). The source project is maintained in
`YKOCFramework_main`; this repository ships the built framework, its public headers,
and the packaging tooling.

`build_xcframework.sh` (and the `myOCFramework` aggregate target) rebuilds the
XCFramework when the source files are present in the working tree. It builds with
`BUILD_LIBRARY_FOR_DISTRIBUTION=YES` and verifies the Swift module and
`.swiftinterface`, the umbrella module map, and both slice architectures before
packaging. `YKOCFramework/PrivacyInfo.xcprivacy` is embedded in the framework.

`XCFramework/YKOCFramework.xcframework.zip` is the same framework packaged for the
Swift Package Manager binary target declared in `Package.swift`.

## Author

edward, 534272374@qq.com

## License

YKOCFramework is available under the MIT license. See the LICENSE file for more info.
