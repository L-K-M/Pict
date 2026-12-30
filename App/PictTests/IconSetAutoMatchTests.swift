import Foundation
import XCTest
import PictKit
@testable import Pict

/// Which matches are strong enough to apply to every app at once, with nobody
/// looking at the result (`IconSetAutoMatch`).
final class IconSetAutoMatchTests: XCTestCase {

    /// A theme with the shapes that matter: names that match exactly, names that
    /// only *extend* an app's name, and names that merely share a word.
    private let theme: Set<String> = [
        "firefox", "google-chrome", "docker", "slack", "spotify",
        "chrome-remote-desktop", "ada-lovelace", "photoshop", "studio",
    ]

    // MARK: The bar

    func testAppliesAnExactName() {
        XCTAssertEqual(IconSetAutoMatch.confidentMatch(appName: "Firefox",
                                                       bundleIdentifier: "org.example.ff",
                                                       in: theme),
                       "firefox")
    }

    func testFullNameWinsOverShorterFragments() {
        XCTAssertEqual(IconSetAutoMatch.confidentMatch(appName: "Alpha Beta",
                                                       bundleIdentifier: "org.example.alphabeta",
                                                       in: ["alpha", "beta", "alpha-beta"]),
                       "alpha-beta")
    }

    func testFragmentsRemainSuggestionsButCannotBeAppliedInBulk() {
        let names: Set<String> = ["alpha", "beta", "toolkit"]
        let suggestions = IconNameGuess.matches(appName: "Alpha Beta",
                                                bundleIdentifier: "org.example.toolkit",
                                                in: names)
        XCTAssertEqual(Set(suggestions.map(\.iconName)), names)
        XCTAssertEqual(suggestions.first?.iconName, "alpha")
        XCTAssertEqual(suggestions.first?.confidence, .prefix)
        XCTAssertNil(IconSetAutoMatch.confidentMatch(appName: "Alpha Beta",
                                                     bundleIdentifier: "org.example.toolkit",
                                                     in: names))
    }

    func testEmptyNormalisedIdentifierCannotMatchAnEmptyKey() {
        XCTAssertNil(IconSetAutoMatch.confidentMatch(appName: "Alpha Beta",
                                                     bundleIdentifier: "",
                                                     in: ["★"]))
    }

    func testEquivalentIconSpellingsHaveAStableOrder() {
        XCTAssertEqual(IconNameGuess.matches(appName: "Alpha Beta", bundleIdentifier: nil,
                                              in: ["alpha_beta", "alpha-beta"]).map(\.iconName),
                       ["alpha-beta", "alpha_beta"])
    }

    func testIdentifierTailDoesNotDisplaceFullIdentifier() {
        XCTAssertEqual(IconSetAutoMatch.confidentMatch(appName: "Alpha Beta",
                                                       bundleIdentifier: "org.example.toolkit",
                                                       in: ["toolkit", "org.example.toolkit"]),
                       "org.example.toolkit")
    }

    /// A set with an icon for GitHub and one for GitHub Desktop.
    func testAppliesTheFirstKnownAlias() {
        XCTAssertEqual(IconSetAutoMatch.confidentMatch(appName: "GitHub Desktop",
                                                       bundleIdentifier: "com.github.GitHubClient",
                                                       in: ["github", "github-desktop"]),
                       "github-desktop")
    }

    /// A hand-written alias is the strongest signal there is — someone decided it.
    func testAppliesAKnownAlias() {
        XCTAssertEqual(IconSetAutoMatch.confidentMatch(appName: "Slack for Teams",
                                                       bundleIdentifier: "com.tinyspeck.slackmacgap",
                                                       in: theme),
                       "slack")
    }

    /// The exclusion that matters. `.prefix` finds `docker` for "Docker Desktop",
    /// which is right — and `chrome-remote-desktop` for an app called Chrome when
    /// the theme has no `chrome`, which is not. Right-more-often-than-not is a good
    /// suggestion and a bad automatic action, so bulk takes neither.
    func testDoesNotApplyAWordBoundaryPrefix() {
        XCTAssertNil(IconSetAutoMatch.confidentMatch(appName: "Chrome",
                                                     bundleIdentifier: "org.example.chrome",
                                                     in: ["chrome-remote-desktop"]))
        XCTAssertNil(IconSetAutoMatch.confidentMatch(appName: "Ada",
                                                     bundleIdentifier: "org.example.ada",
                                                     in: ["ada-lovelace"]))
    }

    func testDoesNotApplyAMerelyRelatedName() {
        // `studio` is a word of the app's name and an icon in the theme; the
        // picker would offer it, and it is nothing like this app.
        XCTAssertNil(IconSetAutoMatch.confidentMatch(appName: "Corel Paint Ink Studio",
                                                     bundleIdentifier: "com.corel.painter",
                                                     in: theme))
    }

    /// `org.gnome.Nautilus` is how a theme spells Nautilus, and the picker will
    /// offer it — but a tail is not the icon's name, so bulk doesn't act on it.
    func testDoesNotApplyAReverseDNSTail() {
        XCTAssertNil(IconSetAutoMatch.confidentMatch(appName: "Nautilus",
                                                     bundleIdentifier: "com.example.Nautilus",
                                                     in: ["org.gnome.Nautilus"]))
    }

    /// The identifier spelled whole is different: freedesktop names an app's
    /// icon after its app-id, so `org.localsend.localsend_app` is the icon's
    /// name exactly and bulk may act on it.
    func testAppliesAnIconNamedAfterTheBundleIdentifier() {
        XCTAssertEqual(IconSetAutoMatch.confidentMatch(appName: "LocalSend",
                                                       bundleIdentifier: "org.localsend.localsend_app",
                                                       in: ["org.localsend.localsend_app"]),
                       "org.localsend.localsend_app")
    }

    /// A ref- or path-shaped identifier is not an app-id, and no icon is named
    /// after one — so it must never reach the exact tier, even though the icon
    /// it points at carries the identifier as a component.
    func testDoesNotApplyForARefShapedIdentifier() {
        XCTAssertNil(IconSetAutoMatch.confidentMatch(
            appName: "LocalSend",
            bundleIdentifier: "app/org.localsend.localsend_app/x86_64/stable",
            in: ["org.localsend.localsend_app"]))
    }

    func testAppliesNothingWhenTheSetHasNothing() {
        XCTAssertNil(IconSetAutoMatch.confidentMatch(appName: "Pict",
                                                     bundleIdentifier: "ch.lkmc.Pict",
                                                     in: theme))
    }

    /// The tiers, stated directly, so a future reordering of `Confidence` can't
    /// quietly move the bar.
    func testOnlyTheTopTwoTiersAreConfident() {
        XCTAssertTrue(IconSetAutoMatch.isConfident(.known))
        XCTAssertTrue(IconSetAutoMatch.isConfident(.exact))
        XCTAssertFalse(IconSetAutoMatch.isConfident(.prefix))
        XCTAssertFalse(IconSetAutoMatch.isConfident(.related))
    }

    /// An exact match must win even when a weaker one sorts alongside it — the
    /// implementation only inspects the head of the ranked list, which is only
    /// sound while the ranking really does put the strongest first.
    func testAnExactNameWinsOverAWeakerNeighbour() {
        XCTAssertEqual(IconSetAutoMatch.confidentMatch(appName: "Chrome",
                                                       bundleIdentifier: "org.example.chrome",
                                                       in: ["chrome", "chrome-remote-desktop"]),
                       "chrome")
    }

    // MARK: Summary

    func testSummaryLeadsWithWhatChanged() {
        let summary = IconSetAutoMatch.summary(
            .init(applied: 12, unmatched: 3, skipped: 2, failed: 0), setName: "Papirus")
        XCTAssertTrue(summary.hasPrefix("Applied 12 icons from Papirus."), summary)
        XCTAssertTrue(summary.contains("2 apps kept"), summary)
        XCTAssertTrue(summary.contains("3 apps had no confident match"), summary)
        XCTAssertFalse(summary.contains("rendered"), "nothing failed, so don't mention it")
    }

    /// "Nothing happened" is the outcome most in need of an explanation, and the
    /// usual reason is that every app already carried the user's own choice.
    func testSummaryExplainsAnEmptyRun() {
        let summary = IconSetAutoMatch.summary(
            .init(applied: 0, unmatched: 0, skipped: 7, failed: 0), setName: "Tela")
        XCTAssertTrue(summary.hasPrefix("Applied 0 icons from Tela."), summary)
        XCTAssertTrue(summary.contains("7 apps kept the icons you'd already given them"), summary)
    }

    func testSummarySingularisesCounts() {
        let summary = IconSetAutoMatch.summary(
            .init(applied: 1, unmatched: 1, skipped: 1, failed: 1), setName: "Breeze")
        XCTAssertTrue(summary.contains("Applied 1 icon from Breeze."), summary)
        XCTAssertTrue(summary.contains("1 app kept the icon"), summary)
        XCTAssertTrue(summary.contains("1 app had no confident match"), summary)
        XCTAssertTrue(summary.contains("1 icon couldn't be rendered"), summary)
    }
}
