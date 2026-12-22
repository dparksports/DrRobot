import SwiftUI

/// Current SDKs declare `State` twice: as a macro whose implementation lives in
/// Xcode's `SwiftUIMacros` plugin, and as the classic property wrapper. With both
/// in scope the compiler picks the macro — and without Xcode installed there is
/// nothing to expand it. An alias can only name the type, so `@PlainState`
/// resolves to the wrapper, which needs no plugin and behaves the same at run
/// time. This is what lets the app build with the bare Command Line Tools.
///
/// (`StateObject`, `EnvironmentObject` and `Environment` have no macro overload
/// in this SDK and are used as always.)
typealias PlainState<T> = State<T>
