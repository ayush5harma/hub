import AVFoundation
import AVKit
import SwiftUI
import HubCore

/// Plays the house walkthrough and says which room is showing. The room is published only when it
/// changes, so the page redraws at most when a chapter starts, not on every tick.
@MainActor @Observable
final class WalkthroughPlayback {
    /// The time observer fires at most this often: twice a second is enough to follow a chapter.
    static let tickInterval = 0.5

    let player = AVPlayer()
    private(set) var currentRoomID: String?
    private(set) var loadedURL: URL?
    @ObservationIgnored private var rooms: [WalkthroughRoom] = []
    @ObservationIgnored private var timeObserver: Any?

    func setRooms(_ rooms: [WalkthroughRoom]) {
        self.rooms = rooms
        updateRoom(at: player.currentTime().seconds)
    }

    /// Loads `url` (a no-op when it is already loaded) and, with `startAt`, plays from there.
    func load(_ url: URL?, startAt: Int?) {
        guard url != loadedURL else { return }
        loadedURL = url
        guard let url else {
            player.replaceCurrentItem(with: nil)
            currentRoomID = nil
            return
        }
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        updateRoom(at: 0)
        if let startAt { seek(to: startAt) }
    }

    /// Jumps to a chapter and plays. The room is marked at once rather than on the next tick.
    func seek(to seconds: Int) {
        guard player.currentItem != nil else { return }
        let time = CMTime(seconds: Double(max(seconds, 0)), preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        updateRoom(at: Double(seconds))
        // Without this a silent-switch phone plays the walkthrough with no sound.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        player.play()
    }

    func start() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: Self.tickInterval, preferredTimescale: 600),
                                                      queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.updateRoom(at: time.seconds) }
        }
    }

    func stop() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
    }

    private func updateRoom(at seconds: Double) {
        guard seconds.isFinite else { return }
        let id = rooms.last { Double($0.startSeconds) <= seconds }?.id
        if id != currentRoomID { currentRoomID = id }
    }
}

/// The house walkthrough: the video, then its rooms in order. A room's start time seeks the video
/// and plays it; under it are what was seen, what was looked for and not seen, and the move-in
/// items that belong to it. The page opens at `startAt` seconds when another screen asks it to.
struct HomeWalkthroughPage: View {
    var startAt: Int? = nil

    @Environment(PlanStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var playback = WalkthroughPlayback()
    @State private var importer = WalkthroughImporter()
    @State private var choosingVideo = false

    /// The 1000 pt of the spec: player on the left and rooms on the right from here up.
    static let wideWidth: CGFloat = 1000

    var body: some View {
        let plan = store.data.moveIn
        let walkthrough = plan?.walkthrough
        let url = HouseMedia.url(for: walkthrough?.file, mediaFolder: store.mediaDirectory)
        GeometryReader { geometry in
            if let plan, let walkthrough {
                layout(plan: plan, walkthrough: walkthrough, url: url, size: geometry.size)
            } else {
                HomeEmptyRow(text: "There is no walkthrough video yet.")
                    .padding(HubTheme.Space.margin)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("House walkthrough")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Replace video", systemImage: "video.badge.plus") { choosingVideo = true }
                        .accessibilityIdentifier("walkthrough.replace")
                } label: {
                    Label("Video actions", systemImage: "ellipsis.circle")
                        .frame(minWidth: HubTheme.Size.minimumTarget, minHeight: HubTheme.Size.minimumTarget)
                }
                .accessibilityIdentifier("walkthrough.actions")
            }
        }
        .walkthroughVideoPicker(isPresented: $choosingVideo, importer: importer)
        .onChange(of: walkthrough?.rooms, initial: true) { _, rooms in playback.setRooms(rooms ?? []) }
        .onChange(of: url, initial: true) { _, url in playback.load(url, startAt: startAt) }
        .onAppear { playback.start() }
        .onDisappear { playback.stop() }
    }

    @ViewBuilder private func layout(plan: MoveInPlan, walkthrough: HouseWalkthrough, url: URL?, size: CGSize) -> some View {
        if size.width >= Self.wideWidth {
            HStack(alignment: .top, spacing: HubTheme.Space.margin) {
                playerColumn(walkthrough, url: url, maxHeight: size.height - 2 * HubTheme.Space.margin)
                    .frame(maxWidth: .infinity)
                ScrollView { roomsColumn(plan: plan, walkthrough: walkthrough) }
                    .accessibilityIdentifier("walkthrough.rooms")
                    .frame(maxWidth: .infinity)
            }
            .padding(HubTheme.Space.margin)
        } else if dynamicTypeSize.isAccessibilitySize {
            // Large text leaves no room to pin half the screen: the whole page scrolls instead.
            ScrollView {
                VStack(spacing: HubTheme.Space.cardGap) {
                    playerColumn(walkthrough, url: url, maxHeight: size.height * 0.5)
                    roomsColumn(plan: plan, walkthrough: walkthrough)
                }
            }
            .accessibilityIdentifier("walkthrough.rooms")
        } else {
            // The player stays put while the rooms scroll, so a tap on a room far down is seen.
            VStack(spacing: 0) {
                playerColumn(walkthrough, url: url, maxHeight: size.height * 0.5)
                    .padding(.top, HubTheme.Space.inner)
                ScrollView { roomsColumn(plan: plan, walkthrough: walkthrough) }
                    .accessibilityIdentifier("walkthrough.rooms")
            }
        }
    }

    private func playerColumn(_ walkthrough: HouseWalkthrough, url: URL?, maxHeight: CGFloat) -> some View {
        VStack(spacing: HubTheme.Space.inner) {
            if url != nil {
                // The real clip is portrait (478 by 850): fit it, never crop, and never taller than the cap.
                VideoPlayer(player: playback.player)
                    .aspectRatio(478.0 / 850.0, contentMode: .fit)
                    .frame(maxHeight: max(maxHeight, 160))
                    .clipShape(RoundedRectangle(cornerRadius: HubTheme.Radius.card, style: .continuous))
                    .accessibilityLabel("House walkthrough video, recorded \(HubFormat.date(walkthrough.recordedOn))")
                    .accessibilityIdentifier("walkthrough.player")
            } else {
                missingFile(walkthrough)
            }
            if importer.importing {
                ProgressView("Adding the video").accessibilityIdentifier("walkthrough.importing")
            }
            if let message = importer.message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(HubType.supporting)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("walkthrough.importMessage")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, HubTheme.Space.margin)
    }

    private func missingFile(_ walkthrough: HouseWalkthrough) -> some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
            Label("The video is not on this \(HubDevice.phone)", systemImage: "video.slash")
                .font(HubType.cardTitle)
            Text("\(walkthrough.file) is not in Hub's storage or in this build. Choose the video from Photos to play it here.")
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
            Button {
                choosingVideo = true
            } label: {
                Label("Choose a video", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
            }
            .buttonStyle(.borderedProminent)
            .tint(HubTheme.Area.home.tint)
            .accessibilityIdentifier("walkthrough.missingFile.choose")
        }
        .fixedSize(horizontal: false, vertical: true)
        .hubCardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("walkthrough.missingFile")
    }

    private func roomsColumn(plan: MoveInPlan, walkthrough: HouseWalkthrough) -> some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.cardGap) {
            if let note = walkthrough.note, !note.isEmpty {
                Text(note)
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("walkthrough.note")
            }
            if walkthrough.rooms.isEmpty {
                HomeEmptyRow(text: "No rooms are marked in this video yet.")
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: HubTheme.cardShape)
            }
            ForEach(walkthrough.rooms) { room in
                roomBlock(room, plan: plan, playable: playback.loadedURL != nil)
            }
        }
        .frame(maxWidth: HubTheme.readableWidth)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, HubTheme.Space.margin)
        .padding(.vertical, HubTheme.Space.inner)
        .padding(.bottom, HubTheme.Space.section)
    }

    private func roomBlock(_ room: WalkthroughRoom, plan: MoveInPlan, playable: Bool) -> some View {
        let current = playback.currentRoomID == room.id
        let items = plan.items(inRoom: room.id)
        return VStack(alignment: .leading, spacing: HubTheme.Space.cardGap) {
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                Button {
                    playback.seek(to: room.startSeconds)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: "play.circle.fill")
                            .foregroundStyle(HubTheme.Area.home.tint)
                            .accessibilityHidden(true)
                        Text(room.name)
                            .font(HubType.cardTitle)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(HouseWalkthrough.clock(room.startSeconds))
                            .font(HubType.supporting.monospacedDigit())
                            .foregroundStyle(HubTheme.secondaryText)
                    }
                    .frame(minHeight: HubTheme.Size.minimumTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!playable)
                .accessibilityLabel("\(room.name), starts at \(HouseWalkthrough.spokenClock(room.startSeconds))")
                .accessibilityHint(playable ? "Plays the video from here" : "The video is not available")
                .accessibilityAddTraits(current ? .isSelected : [])
                .accessibilityIdentifier("walkthrough.room.\(room.id)")
                if current {
                    Label("Showing now", systemImage: "dot.radiowaves.left.and.right")
                        .font(HubType.cardStatus.weight(.semibold))
                        .foregroundStyle(HubTheme.Area.home.textTint)
                        .accessibilityIdentifier("walkthrough.room.\(room.id).current")
                }
                list("In the house", room.present, symbol: "checkmark.circle.fill", id: "walkthrough.room.\(room.id).present")
                list("Not seen", room.missing, symbol: "questionmark.circle", id: "walkthrough.room.\(room.id).missing")
            }
            .hubCardSurface()
            if !items.isEmpty {
                HubRowGroup {
                    ForEach(items) { item in
                        HubListRow(item.title, subtitle: MoveInText.rowSubtitle(item), symbol: MoveInText.symbol(item.status),
                                   area: item.status.isStillToBuy ? .home : nil, hint: "Opens the item",
                                   identifier: "walkthrough.item.\(item.id)", tap: .push { HomeMoveInItemPage(itemID: item.id) })
                    }
                }
            }
        }
    }

    @ViewBuilder private func list(_ title: String, _ entries: [String], symbol: String, id: String) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    Label(entry, systemImage: symbol)
                        .font(HubType.supporting)
                        .labelStyle(WalkthroughEntryLabelStyle())
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title): " + entries.joined(separator: ", "))
            .accessibilityIdentifier(id)
        }
    }
}

/// A symbol and text that wraps under the text, not under the symbol.
private struct WalkthroughEntryLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.foregroundStyle(HubTheme.secondaryText)
            configuration.title.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
