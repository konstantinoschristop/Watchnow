//
//  MovieNightMatchView.swift
//  Watchnow
//
//  The payoff screen. Every title the group kept is shown as an equal poster
//  in one grid — no winner, no "also kept" tier — and the user either taps
//  a poster to read about it or lets "Pick a Movie" choose. If there was no
//  unanimous title the closest calls take the grid's place. "Deal again"
//  re-rolls a fresh deck; "Start over" returns to setup.
//
//  The screen is staged rather than just shown: the heading lands, the
//  posters are dealt onto the table one by one, then the buttons arrive. And
//  "Pick a Movie" is a small drum roll — a spotlight skips across the
//  posters, slows, and stops on the night's film before its page opens. The
//  backdrop and the dark appearance come from the container
//  (`MovieNightBackdrop`); Reduce Motion skips all of the staging.
//

import SwiftUI
import Kingfisher

struct MovieNightMatchView: View {

    @ObservedObject var vm: MovieNightViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Entrance
    @State private var introShown = false
    @State private var dealtCount = 0
    @State private var controlsShown = false
    @State private var revealFinished = false

    // Pick a Movie
    @State private var pickPhase: PickPhase = .idle
    @State private var spotlight: Int?
    @State private var pickedTitle = ""
    @State private var pickTask: Task<Void, Never>?

    private enum PickPhase: Equatable { case idle, rolling, landed }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                if vm.matches.isEmpty {
                    noMatch
                } else {
                    matched
                }

                // One native ad at the foot of the match screen.
                NativeAdRow()
                    .opacity(controlsShown ? 1 : 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
            // Past a phone's width the column stops growing and centres, so
            // the posters stay poster-sized on iPad and Duo's inner display.
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .task { await reveal() }
        .onDisappear { pickTask?.cancel() }
        .sensoryFeedback(.impact(weight: .light), trigger: dealtCount)
        .sensoryFeedback(.selection, trigger: spotlight)
        .sensoryFeedback(.success, trigger: pickPhase) { _, phase in phase == .landed }
    }

    // MARK: - Matches

    @ViewBuilder
    private var matched: some View {
        intro(symbol: "popcorn.fill",
              title: String(localized: "Your Matches Tonight",
                            comment: "Movie Night results: heading above the films everyone kept"),
              message: matchSummary)
        posterGrid(vm.matches)
        VStack(spacing: 12) {
            pickButton
            dealRow
        }
        // Taps are blocked while the spotlight runs, but the buttons keep
        // their colour — greyed-out would dull the moment it lands.
        .allowsHitTesting(pickPhase == .idle)
        .opacity(controlsShown ? 1 : 0)
        .offset(y: controlsShown ? 0 : 16)
    }

    /// "You both kept 5 titles. Tap any to explore." — worded for how many
    /// people played and how many titles came through.
    private var matchSummary: String {
        let count = vm.matches.count
        switch (vm.playerCount, count) {
        case (1, 1):
            return String(localized: "You kept this one. Tap it to explore.",
                          comment: "Movie Night results, solo player with a single kept film")
        case (1, _):
            return String(localized: "You kept \(count) titles. Tap any to explore.",
                          comment: "Movie Night results, solo player: number of kept films")
        case (2, 1):
            return String(localized: "You both kept this one. Tap it to explore.",
                          comment: "Movie Night results, two players with a single shared film")
        case (2, _):
            return String(localized: "You both kept \(count) titles. Tap any to explore.",
                          comment: "Movie Night results, two players: number of shared films")
        case (_, 1):
            return String(localized: "Everyone kept this one. Tap it to explore.",
                          comment: "Movie Night results, three or more players with a single shared film")
        default:
            return String(localized: "Everyone kept \(count) titles. Tap any to explore.",
                          comment: "Movie Night results, three or more players: number of shared films")
        }
    }

    // MARK: - No match

    @ViewBuilder
    private var noMatch: some View {
        intro(symbol: "questionmark",
              title: String(localized: "No unanimous pick",
                            comment: "Movie Night results: nobody kept the same film"),
              message: String(localized: "Nobody landed on the same title — here's what came closest, or deal a fresh round.",
                              comment: "Movie Night results with no match: explanation"))
        if !vm.closestPicks.isEmpty {
            posterGrid(vm.closestPicks)
        }
        VStack(spacing: 12) {
            primaryButton(Text("Deal again"), icon: "arrow.triangle.2.circlepath") { vm.dealAgain() }
            secondaryButton("Start over", icon: "slider.horizontal.3") { vm.backToSetup() }
        }
        .opacity(controlsShown ? 1 : 0)
        .offset(y: controlsShown ? 0 : 16)
    }

    // MARK: - Pieces

    private func intro(symbol: String, title: String, message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .appFont(22, weight: .semibold, relativeTo: .title2)
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background { Circle().fill(LinearGradient.movieNightAccent) }
                .shadow(color: .accentColor.opacity(0.45), radius: 10, y: 4)
                .symbolEffect(.bounce, value: introShown)
                .scaleEffect(introShown ? 1 : 0.4)
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.72))
            }
            .multilineTextAlignment(.center)
            .offset(y: introShown ? 0 : 12)
        }
        .frame(maxWidth: .infinity)
        .opacity(introShown ? 1 : 0)
    }

    /// Every poster at the same size. Three columns normally, two at the
    /// accessibility text sizes; with fewer titles than columns the grid
    /// narrows to what it holds, so one or two posters sit centred at a
    /// sensible size instead of stretching across the screen.
    private func posterGrid(_ results: [Result]) -> some View {
        let spacing: CGFloat = 12
        let preferred = dynamicTypeSize.isAccessibilitySize ? 2 : 3
        let count = max(1, min(preferred, results.count))
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: count),
            spacing: spacing
        ) {
            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                let dealt = index < dealtCount
                MatchPosterCard(result: result, emphasis: emphasis(of: index)) {
                    vm.detailTarget = result
                }
                // Dealt onto the table: each card drops in from below with a
                // slight alternating tilt, in order.
                .opacity(dealt ? 1 : 0)
                .scaleEffect(dealt ? 1 : 0.82)
                .rotationEffect(.degrees(dealt ? 0 : (index.isMultiple(of: 2) ? -6 : 6)))
                .offset(y: dealt ? 0 : 36)
                .zIndex(spotlight == index ? 1 : 0)
                .allowsHitTesting(dealt && pickPhase == .idle)
            }
        }
        .frame(maxWidth: count < preferred ? CGFloat(count) * 150 + CGFloat(count - 1) * spacing : .infinity)
    }

    private func emphasis(of index: Int) -> MatchPosterCard.Emphasis {
        guard let spotlight else { return .normal }
        return spotlight == index ? .spotlit : .dimmed
    }

    private var dealRow: some View {
        HStack(spacing: 12) {
            secondaryButton("Deal again", icon: "arrow.triangle.2.circlepath") { vm.dealAgain() }
            secondaryButton("Start over", icon: "slider.horizontal.3") { vm.backToSetup() }
        }
    }

    // MARK: - Buttons

    /// Reads "Pick a Movie"; while the spotlight runs, "Picking…"; and when
    /// it stops, the title it chose.
    private var pickButton: some View {
        switch pickPhase {
        case .idle:
            primaryButton(Text("Pick a Movie"), icon: "dice.fill", action: pickRandomMovie)
        case .rolling:
            primaryButton(Text("Picking…"), icon: "sparkles") {}
        case .landed:
            primaryButton(Text("It's \(pickedTitle)!"), icon: "popcorn.fill") {}
        }
    }

    private func primaryButton(_ title: Text, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { title } icon: { Image(systemName: icon) }
                .appFont(17, weight: .bold, relativeTo: .body)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.opacity)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 54)
                .padding(.horizontal, 12)
                .background { LinearGradient.movieNightAccent }
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.panel, style: .continuous))
                .shadow(color: .accentColor.opacity(0.4), radius: 12, y: 6)
        }
        .buttonStyle(MNPressableStyle())
    }

    private func secondaryButton(_ title: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .appFont(15, weight: .semibold, relativeTo: .subheadline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 48)
                .background(Color.white.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.panel, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: AppRadius.panel, style: .continuous)
                        .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
                )
        }
        .buttonStyle(MNPressableStyle())
    }

    // MARK: - Entrance

    /// The staging: a beat, then the heading, then the posters one by one,
    /// then the buttons. It waits out the end-of-session interstitial, which
    /// is raised over this screen the moment it appears — otherwise the whole
    /// reveal would play behind the ad. Everything lands in its final state
    /// even if the task is cancelled part-way (say, a poster is opened
    /// early), and it doesn't replay when returning from a details page.
    private func reveal() async {
        guard !revealFinished else { return }
        let total = vm.matches.isEmpty ? vm.closestPicks.count : vm.matches.count

        if !reduceMotion {
            try? await Task.sleep(for: .milliseconds(400))
            while InterstitialAdManager.shared.isPresenting, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
            }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.7)) { introShown = true }
            try? await Task.sleep(for: .milliseconds(450))

            // Quicker per card as the grid gets bigger, so the whole deal
            // never drags past about a second.
            let gap = Int(min(110, 900 / max(total, 1)))
            for dealt in stride(from: 1, through: total, by: 1) {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) { dealtCount = dealt }
                try? await Task.sleep(for: .milliseconds(gap))
            }
            try? await Task.sleep(for: .milliseconds(150))
        }

        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) {
            introShown = true
            dealtCount = total
            controlsShown = true
        }
        revealFinished = true
    }

    // MARK: - Pick a Movie

    /// Chooses at random from the matches, then runs the spotlight to it and
    /// opens its details through the same `detailTarget` a poster tap uses.
    /// With Reduce Motion on there is no drum roll — it just opens.
    private func pickRandomMovie() {
        let titles = vm.matches
        guard let winnerIndex = titles.indices.randomElement() else { return }
        let winner = titles[winnerIndex]

        guard !reduceMotion else {
            open(winner)
            return
        }
        pickTask?.cancel()
        pickTask = Task { await roll(across: titles.count, landingOn: winnerIndex, winner: winner) }
    }

    /// A spotlight hops from poster to poster, slowing as it goes, and stops
    /// on `winnerIndex`; the rest dim, the button names the film, and after a
    /// moment its page opens.
    private func roll(across count: Int, landingOn winnerIndex: Int, winner: Result) async {
        pickedTitle = winner.getResultTitle()
        pickPhase = .rolling

        // Work backwards from the winner so the last hop is always on it.
        let hops = count > 1 ? 12 : 1
        let first = ((winnerIndex - (hops - 1)) % count + count) % count
        for hop in 0..<hops {
            withAnimation(.easeOut(duration: 0.12)) { spotlight = (first + hop) % count }
            let progress = Double(hop) / Double(max(hops - 1, 1))
            try? await Task.sleep(for: .milliseconds(Int(70 + 190 * progress * progress)))
            if Task.isCancelled { return resetPick() }
        }

        withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { pickPhase = .landed }
        AccessibilityNotification.Announcement(String(localized: "It's \(pickedTitle)!",
                                                      comment: "Movie Night: announced when Pick a Movie lands on a film")).post()
        try? await Task.sleep(for: .milliseconds(900))
        if Task.isCancelled { return resetPick() }

        open(winner)
        // Cleared once the details page covers the screen, so the grid is
        // back to equal posters when the user returns.
        try? await Task.sleep(for: .milliseconds(600))
        resetPick()
    }

    private func resetPick() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            spotlight = nil
            pickPhase = .idle
        }
    }

    private func open(_ result: Result) {
        vm.detailTarget = result
        // Asked here rather than when this screen appears: the results phase
        // fires the app's one interstitial, and a review sheet raised behind
        // a fullscreen ad is simply discarded — spending the four-month
        // throttle on nothing. By the time someone taps through, the ad is
        // long gone and they have a decision they liked.
        ReviewRequestManager.requestReview(for: .movieNightMatch)
    }
}

// MARK: - MatchPosterCard

/// One kept film: its poster at 2:3, a soft gradient at the foot, and the
/// title and TMDB rating over it. Every card in the grid is this view, so
/// none can outrank another — `emphasis` is only ever the passing spotlight
/// of "Pick a Movie".
private struct MatchPosterCard: View {

    enum Emphasis { case normal, spotlit, dimmed }

    let result: Result
    var emphasis: Emphasis = .normal
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            poster
                .overlay(alignment: .bottomLeading) { caption }
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                        .strokeBorder(emphasis == .spotlit ? Color.white : .white.opacity(0.10),
                                      lineWidth: emphasis == .spotlit ? 2.5 : 0.5)
                )
                .shadow(color: emphasis == .spotlit ? .accentColor.opacity(0.9) : .black.opacity(0.35),
                        radius: emphasis == .spotlit ? 18 : 8,
                        y: emphasis == .spotlit ? 0 : 4)
        }
        .buttonStyle(MNPressableStyle())
        .scaleEffect(emphasis == .spotlit ? 1.07 : (emphasis == .dimmed ? 0.97 : 1))
        .opacity(emphasis == .dimmed ? 0.35 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(String(localized: "Opens details", comment: "Accessibility hint on a Movie Night result poster"))
        .accessibilityAddTraits(.isButton)
    }

    /// The artwork fills a fixed 2:3 frame sized by the column, so posters
    /// with a slightly different native ratio are cropped, never stretched.
    private var poster: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                KFImage.url(result.getPosterURL())
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(result.getResultTitle())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
            if let rating {
                Label(rating, systemImage: "star.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.yellow)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .padding(.top, 36)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
        }
    }

    /// Hidden when TMDB has no votes yet — "0.0" reads as a terrible film
    /// rather than as an unrated one.
    private var rating: String? {
        guard let average = result.vote_average, average > 0 else { return nil }
        return average.ratingText
    }

    private var accessibilityLabel: String {
        guard let rating else { return result.getResultTitle() }
        return String(localized: "\(result.getResultTitle()), rated \(rating)",
                      comment: "Accessibility, Movie Night result poster: title and rating")
    }
}
