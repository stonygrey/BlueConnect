// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Foundation;

namespace Zaffre;

/// <summary>
/// An app built with the iOS 27 SDK must adopt the UIScene lifecycle, or iOS 27
/// ends it at launch. The Info.plist scene manifest names this class. MAUI's
/// base class does the work.
/// </summary>
[Register("SceneDelegate")]
public class SceneDelegate : MauiUISceneDelegate
{
}
