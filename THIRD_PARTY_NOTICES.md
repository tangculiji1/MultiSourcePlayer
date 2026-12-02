# MultiSourcePlayer v2 — Third-Party Notices

MultiSourcePlayer v2 is based on
[fei256/yingxiaios](https://github.com/fei256/yingxiaios) (GNU GPL version 3,
snapshot head `a30d601`), itself derived from jo32/tvbox-silicon. This
project is licensed under the GNU General Public License version 3 (see
[LICENSE](LICENSE)). The notices below cover the main third-party
components carried in this repository. Component licenses in
`Vendor/*/LICENSE*`, `Vendor/*/licenses/`, `Vendor/*/UPSTREAM.md` and
`App/Resources/ThirdPartyNotices.txt` remain authoritative.

## Included components

- **KSPlayer** — https://github.com/kingslay/KSPlayer
  Source revision `be7f60d3b94a0941c643fe8699113cfce4f08e83`. GNU GPL version 3.
  Local playback engine and Metal renderer.
- **QuickJS (quickjs-ng)** — https://github.com/quickjs-ng/quickjs, tag `v0.17.0`
  MIT License. JavaScript engine used by the script runtime.
- **FFmpegKit compatibility code** — https://github.com/kingslay/FFmpegKit,
  tag `6.1.4`, commit `c32be9bfb628042737ad3ef622e930c5c7b15954`
  GNU GPL version 3. Bridge headers/code only; no prebuilt FFmpegKit
  framework is downloaded or linked.
- **swift-perception** — https://github.com/pointfreeco/swift-perception,
  version `2.0.10`. MIT License.
- **swift-syntax** — https://github.com/swiftlang/swift-syntax,
  version `600.0.1`. Apache License 2.0.
- **FongMi/TV JavaScript assets** — https://github.com/FongMi/TV
  GNU GPL version 3. Reference commits `c616c0aa3613e87529791587a9f71b78c278c991`
  (cheerio.min.js, crypto-js.js) and `4a11089cb6a1377cbf437ebccd24468296357132`
  (cat.js, gbk.js, similarity.js), unmodified.
- **FFmpeg, davs2, uavs3d, libbluray and other native dependencies** —
  built from the pinned upstream sources recorded in
  `Vendor/dependency-downloads.json` and the `Scripts/build-*.sh` scripts.
  FFmpeg itself is fetched from upstream at build time; davs2 is
  GPL-2.0-or-later and uavs3d is BSD-3-Clause. The combined FFmpeg build in
  v2 enables GPL components (davs2) and must **not** be described as
  LGPL-only.

## Excluded in v2

- **AV3A reference decoder — excluded in full.** The Dreamello/av3a
  reference source, its local FFmpeg adapter, its build scripts and its
  download/fetch paths were removed (Vendor/AV3A and all AV3A build,
  validation and workflow references). v2 contains no AV3A source, no
  AV3A decoder library and no AV3A decoding capability, and the FFmpeg
  build no longer uses `--enable-nonfree`.
- **`Transforms.swift` — rewritten for this project.** The original file
  (`Vendor/KSPlayer/Sources/KSPlayer/Metal/Transforms.swift`, Voxxel
  copyright, no license) was replaced with a clean-room rewrite by
  MultiSourcePlayer contributors (GPL-3.0-only). The matrix entries are
  identical, including the legacy euler angle convention the
  device-motion code was built against.
- **`jsencrypt.js` — excluded.** The unsigned bundled copy of jsencrypt
  (`Sources/TVCore/ScriptAssets/js/lib/jsencrypt.js`) was removed, along
  with its import in `Sources/TVCore/ScriptAssets/sites/_lite.js` and its
  retired-library mapping. Note: `_lite.js` still exports `rsaEncrypt` /
  `rsaDecrypt` helpers that used the `JSEncrypt` global, and the Guazi
  site script calls them, so RSA PKCS#1 v1.5 from lite site scripts is
  currently unserved until a native replacement is added (see the v2
  build notes). The native crypto host (`ScriptCrypto.swift`) has no
  PKCS#1 v1.5 RSA operation today.
- **FFmpeg / libbluray / davs2 and similar runtimes** are not shipped in
  this repository; they must be obtained and built separately under their
  own upstream licenses, as the build scripts describe.
