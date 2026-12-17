import RefocusCore
import SwiftUI

struct ClosedTabHistoryView: View {
    let tabs: [ClosedBrowserTab]
    let reopen: (ClosedBrowserTab) -> Void
    @State private var expanded = false
    @State private var query = ""
    @State private var site: String?
    @State private var page = 0
    private let pageSize = 8

    var body: some View {
        let entries = ClosedTabHistory.entries(from: tabs)
        DisclosureGroup(isExpanded: $expanded) {
            if expanded {
                results(entries)
            }
        } label: {
            LabeledContent("Closed Tab History", value: "\(entries.count) links")
        }
    }

    private func results(_ entries: [ClosedTabHistory.Entry]) -> some View {
        let sites = Set(entries.map(\.site)).sorted()
        let selected = site.flatMap { sites.contains($0) ? $0 : nil }
        let matches = entries.filter { (selected == nil || $0.site == selected) && $0.matches(query) }
        let lastPage = max(0, (matches.count - 1) / pageSize)
        let currentPage = min(page, lastPage)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Search titles or sites", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: query) { _, _ in page = 0 }
                Menu(selected ?? "All sites") {
                    Button("All sites") { site = nil; page = 0 }
                    ForEach(sites, id: \.self) { name in
                        Button(name) { site = name; page = 0 }
                    }
                }.fixedSize()
            }
            if matches.isEmpty {
                Text(entries.isEmpty ? "No tabs have been closed yet." : "No links match your search.")
                    .foregroundStyle(.secondary).font(.caption)
            }
            ForEach(matches.dropFirst(currentPage * pageSize).prefix(pageSize)) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.latest.title.isEmpty ? entry.site : entry.latest.title).lineLimit(1)
                        Text("\(entry.site) · \(entry.latest.closedAt.formatted(date: .abbreviated, time: .shortened))"
                            + (entry.count > 1 ? " · closed \(entry.count)×" : ""))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button("Open") { reopen(entry.latest) }
                        .help("Open the saved link. Website and entertainment limits still apply.")
                }
            }
            if lastPage > 0 {
                HStack {
                    Text("\(currentPage * pageSize + 1)–\(min(matches.count, (currentPage + 1) * pageSize)) of \(matches.count)")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Previous") { page = currentPage - 1 }.disabled(currentPage == 0)
                    Button("Next") { page = currentPage + 1 }.disabled(currentPage >= lastPage)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
