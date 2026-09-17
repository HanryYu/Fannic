import SwiftUI
import FanlineCore

struct ProfileStrip: View {
    @Bindable var store: AppStore
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(store.profiles) { profile in
                    let selected = store.selectedProfileID == profile.id
                    Button { store.select(profile.id) } label: {
                        VStack(spacing: 7) {
                            CurveThumbnail(profile: profile, selected: selected).frame(height: 31)
                            HStack(spacing: 4) {
                                if store.activeProfile?.id == profile.id { Image(systemName: "play.fill").font(.system(size: 8)) }
                                Text(profile.name).lineLimit(1)
                            }.font(.system(size: 12, weight: selected ? .semibold : .regular))
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .frame(width: 136, height: 82)
                        .background(selected ? Color.accentColor.opacity(0.06) : Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? Color.accentColor : Color.primary.opacity(0.09), lineWidth: selected ? 1.5 : 1))
                        .foregroundStyle(selected ? Color.accentColor : .primary)
                    }.buttonStyle(.plain)
                    .accessibilityLabel("\(profile.name) profile")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .contextMenu {
                        Button("Duplicate") { store.select(profile.id); store.createProfile(duplicating: true) }
                        Button("Apply profile") { store.select(profile.id); Task { await store.applyProfile() } }.disabled(!store.canApply)
                    }
                }
                Button { store.createProfile() } label: {
                    VStack(spacing: 9) {
                        Image(systemName: "plus").font(.system(size: 22, weight: .light))
                        Text("New profile").font(.system(size: 12))
                    }.frame(width: 128, height: 82)
                        .foregroundStyle(.secondary)
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                }.buttonStyle(.plain).help("Create a temperature-based profile")
            }.padding(.horizontal, 26).padding(.vertical, 18)
        }.scrollIndicators(.hidden)
    }
}
