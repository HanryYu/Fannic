import SwiftUI
import FanlineCore

struct ProfileStrip: View {
    @Bindable var store: AppStore
    @FocusState private var focusedProfileID: UUID?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.tr("Profiles"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Ink.secondary)
                Spacer(minLength: 0)
                Button { guard ProfileEditCommit.send(for: store) else { return }; store.createProfile() } label: {
                    Image(systemName: "plus")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("Create a temperature-based profile (⌘N)"))
                .accessibilityLabel(L10n.tr("New profile"))
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .frame(height: 36)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(store.profiles) { profile in
                            profileRow(profile)
                                .id(profile.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                }
                .onAppear { proxy.scrollTo(store.selectedProfileID, anchor: .center) }
                .onChange(of: store.selectedProfileID) { _, id in
                    proxy.scrollTo(id, anchor: .center)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Ink.hairline.frame(height: 1)
            HStack {
                SettingsLink {
                    Label(L10n.tr("Settings"), systemImage: "gearshape")
                }
                .help(L10n.tr("Settings (⌘,)"))
                Spacer(minLength: 0)
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11))
            .padding(.horizontal, 14)
            .frame(height: 42)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func profileRow(_ profile: FanProfile) -> some View {
        let selected = store.selectedProfileID == profile.id
        let active = store.activeProfile?.id == profile.id && store.pendingProfileID != profile.id
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button {
            guard ProfileEditCommit.send(for: store) else { return }; store.requestProfileActivation(profile.id)
            focusedProfileID = profile.id
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(profile.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        if active { Circle().fill(Ink.live).frame(width: 5, height: 5) }
                        Text(store.pendingProfileID == profile.id
                             ? L10n.tr("Starting…")
                             : active ? L10n.tr("Active") : L10n.tr("%d points", profile.points.count))
                            .font(.system(size: 10.5))
                            .foregroundStyle(active ? Color.white.opacity(0.9) : Ink.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CurveThumbnail(profile: profile, selected: selected,
                               marker: store.activeProfile?.id == profile.id ? store.snapshot?.temperature : nil)
                    .frame(width: 46, height: 22)
            }
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Color.white.opacity(selected ? 0.20 : 0.06), in: shape)
            .overlay { shape.strokeBorder(Color.white.opacity(selected ? 0.26 : 0.08), lineWidth: 1 / displayScale) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focusedProfileID, equals: profile.id)
        .onMoveCommand { direction in
            guard focusedProfileID == profile.id else { return }
            moveSelection(direction)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(profile.name)
        .accessibilityLabel(L10n.tr("%@, %@", profile.name as NSString,
                                    store.pendingProfileID == profile.id
                                        ? L10n.tr("Starting") as NSString
                                        : store.activeProfile?.id == profile.id
                                            ? L10n.tr("Active") as NSString
                                            : L10n.tr("%d points", profile.points.count) as NSString))
        .contextMenu {
            Button(L10n.tr("Duplicate")) { guard ProfileEditCommit.send(for: store) else { return }; store.select(profile.id); store.createProfile(duplicating: true) }
            Button(L10n.tr("Activate profile")) { guard ProfileEditCommit.send(for: store) else { return }; store.requestProfileActivation(profile.id) }
        }
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        guard let index = store.profiles.firstIndex(where: { $0.id == store.selectedProfileID }) else { return }
        let next: Int
        switch direction {
        case .up: next = index - 1
        case .down: next = index + 1
        default: return
        }
        guard store.profiles.indices.contains(next) else { return }
        let id = store.profiles[next].id
        guard ProfileEditCommit.send(for: store) else { return }
        store.requestProfileActivation(id)
        focusedProfileID = id
    }
}
