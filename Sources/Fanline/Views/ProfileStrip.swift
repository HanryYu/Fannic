import SwiftUI
import FanlineCore

struct ProfileStrip: View {
    @Bindable var store: AppStore
    @FocusState private var focusedProfileID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.tr("Profiles"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button { guard ProfileEditCommit.send(for: store) else { return }; store.createProfile() } label: {
                    Image(systemName: "plus")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("Create a temperature-based profile (⌘N)"))
                .accessibilityLabel(L10n.tr("New profile"))
            }
            .padding(.horizontal, 12)
            .frame(height: 42)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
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

            Divider()
            HStack {
                SettingsLink {
                    Label(L10n.tr("Settings"), systemImage: "gearshape")
                }
                .help(L10n.tr("Settings (⌘,)"))
                Spacer(minLength: 0)
                Menu {
                    Button(L10n.tr("Import Profiles…")) { guard ProfileEditCommit.send(for: store) else { return }; store.importProfiles() }
                    Button(L10n.tr("Export Profiles…")) { guard ProfileEditCommit.send(for: store) else { return }; store.exportProfiles() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(width: 22, height: 22)
                }
                .help(L10n.tr("Import or export profiles"))
                .accessibilityLabel(L10n.tr("Profile library"))
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11))
            .padding(.horizontal, 12)
            .frame(height: 42)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func profileRow(_ profile: FanProfile) -> some View {
        let selected = store.selectedProfileID == profile.id
        return Button {
            guard ProfileEditCommit.send(for: store) else { return }; store.requestProfileActivation(profile.id)
            focusedProfileID = profile.id
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selected ? Color.accentColor : Color.primary)
                        .lineLimit(1)
                    Text(store.pendingProfileID == profile.id
                         ? L10n.tr("Starting…")
                         : store.activeProfile?.id == profile.id
                            ? L10n.tr("Active")
                            : L10n.tr("%d points", profile.points.count))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(selected ? Color.accentColor.opacity(0.12) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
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
