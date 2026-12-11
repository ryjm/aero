# Agent rules

Run `bash scripts/check.sh` before committing; CI runs it too. Each rule below is enforced by a check that fails on a mistake this repository has made before.

| Rule | Check | Past mistakes |
| --- | --- | --- |
| No `//` comments in Swift. Say it in a name, a type or a test; `///` only documents an API. | `check-swift-comments.py` | 560eb88 |
| Unit and live tests wait on a signal, never a fixed sleep or a wall-clock deadline. | `check-test-waits.py` | 8435012 → 4733f56, c0ad3fc, dc70eaa |
| UI tests wait on settled state through `UITestWait.swift`. | `check-uitest-waits.py` | 40cb71c, f464f81, ceedcae |
| UI tests find elements by strict identifier through `UITestElement.swift`. | `check-uitest-element.py` | 43fd43f, 2a76474 |
| Presentation closures are `@MainActor`; `#require` wraps no `while:` closure or nested `#require`. | `check-swift6-isolation.py` | 6b48dc5, 61c777e, 423a116 |
| No pre-iOS 17 SwiftUI or ObjC APIs in `App/`. | `check-ios17-apis.py` | bd5e71d |

`check-swift-comments.py` and `check-test-waits.py` let the occurrences that predate them stay, listed in `scripts/allowlists/` by file and enclosing function, each with a reason. Never add an entry or raise a count to pass a check; lower the count or delete the entry when you remove an occurrence.
