import Charts
import SwiftUI

/// The same catalog drives the profile buttons and the chart titles.
enum ProfileMetric: String, CaseIterable {
  case following = "following_count"
  case followers = "followers_count"
  case posts = "statuses_count"
  case media = "media_count"
  case likes = "favourites_count"
  case listed = "listed_count"

  var label: LocalizedStringKey {
    switch self {
    case .following: "Following"
    case .followers: "Followers"
    case .posts: "Posts"
    case .media: "Media"
    case .likes: "Likes"
    case .listed: "Listed"
    }
  }
}

@available(iOS 26.0, *)
struct ProfileMetricSheet: View {
  let owner: String
  let userID: String
  let field: ProfileMetric
  @EnvironmentObject private var store: AppStore
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    AppScreen(title: field.label) {
      ProfileResource(load: {
        try await store.metric(owner: owner, id: userID, field: field.rawValue)
      }) { samples in
        if samples.isEmpty {
          AppEmptyState(
            symbol: "chart.xyaxis.line", title: "No Data",
            detail: "No saved measurements were found for this account."
          )
        } else {
          ProfileMetricChart(samples: samples)
        }
      }
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done", role: .close) { dismiss() }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }
}

extension NativeSample {
  var date: Date { Date(timeIntervalSince1970: Double(timestampMs) / 1000) }
}

@available(iOS 26.0, *)
struct ProfileMetricChart: View {
  enum Period: Int, CaseIterable {
    case all = 0, week = 7, month = 30, quarter = 90, year = 365

    var label: LocalizedStringKey {
      switch self {
      case .all: "All"
      case .week: "7D"
      case .month: "30D"
      case .quarter: "90D"
      case .year: "1Y"
      }
    }

    // Anchor the period to the last sync, even when the device is offline.
    func points(in samples: [NativeSample]) -> [NativeSample] {
      guard self != .all, let last = samples.last else { return samples }
      let start = last.timestampMs - Int64(rawValue) * 86_400_000
      return Array(samples.drop { $0.timestampMs < start })
    }
  }

  let samples: [NativeSample]
  @State private var period = Period.all
  @State private var selection: Date?
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let points = period.points(in: samples)
    ScrollView {
      VStack(alignment: .leading, spacing: AppStyle.edge) {
        Picker("Time Range", selection: $period) {
          ForEach(Period.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        .onChange(of: period) { selection = nil }
        if let first = points.first, let last = points.last {
          let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
            : AnyLayout(HStackLayout(alignment: .top))
          layout {
            stat("Start", first.value)
            stat("Latest", last.value)
            stat("Change", last.value - first.value, signed: true)
          }
          let nearest = selection.flatMap { date in
            points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
          } ?? last
          HStack {
            Text(nearest.date, format: .dateTime.year().month().day().hour().minute())
            Spacer()
            Text(nearest.value, format: .number).bold()
          }
          .font(AppStyle.detail).monospacedDigit()
          plot(points, current: nearest)
          Text("\(points.count) data points")
            .font(.footnote).foregroundStyle(AppStyle.secondary)
        }
      }
      .padding(AppStyle.edge)
    }
  }

  private func stat(_ title: LocalizedStringKey, _ value: Int64, signed: Bool = false) -> some View {
    VStack(alignment: .leading, spacing: AppStyle.lineGap) {
      Text(title).font(.footnote).foregroundStyle(AppStyle.secondary)
      Text(verbatim: (signed && value > 0 ? "+" : "") + value.formatted())
        .font(AppStyle.identity).monospacedDigit()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func plot(_ points: [NativeSample], current: NativeSample) -> some View {
    Chart {
      ForEach(points.indices, id: \.self) { index in
        let point = points[index]
        LineMark(x: .value("Date", point.date), y: .value("Count", point.value))
      }
      if selection != nil {
        RuleMark(x: .value("Date", current.date)).foregroundStyle(AppStyle.secondary)
      }
      PointMark(x: .value("Date", current.date), y: .value("Count", current.value))
    }
    .chartYScale(domain: .automatic(includesZero: false))
    .chartXSelection(value: $selection)
    .frame(height: 200)
  }
}
