import SwiftUI
import UIKit

// 热点聚合：微博热搜（全品类，默认隐藏内娱）+ 懂球帝足球头条
// 点条目优先跳对应 App，失败回退网页版。只聚合标题与链接。

struct HotItem: Identifiable {
    let id = UUID()
    var rank: Int
    var title: String
    var heat: Int
    var label: String        // 新/热/沸/爆/置顶
    var meta: String         // 右侧小字（时间·评论数等）
    var isFootball: Bool
    var isEntertainment: Bool
    var appURL: URL?
    var webURL: URL?
}

enum Source: String, CaseIterable {
    case weibo = "🔥 微博热搜"
    case dongqiudi = "⚽ 懂球帝足球"
}

let footballKeywords = ["足球","转会","英超","西甲","意甲","德甲","法甲","欧冠","中超","国足","世界杯",
    "皇马","巴萨","巴塞罗那","曼联","曼城","利物浦","切尔西","阿森纳","热刺","拜仁","巴黎","国米",
    "国际米兰","AC米兰","尤文","马竞","多特","纽卡","梅西","C罗","姆巴佩","哈兰德","贝林厄姆",
    "亚马尔","内马尔","萨拉赫","凯恩","德布劳内","维尼修斯","罗德里","主帅","点球",
    "红牌","绝杀","帽子戏法","金球奖","eFootball","实况足球","FIFA","亚冠","足协","武磊"]

let entertainmentCategories: Set<String> = ["剧集","综艺","盛典","电影","音乐","明星","电视剧"]
let entertainmentKeywords = ["内场","红毯","盛典","综艺","演唱会","粉丝","应援","恋情","机场图","路透",
    "杀青","开机","定档","收视率","爱豆","偶像","选秀","代言","票房","新剧","新片","官宣出演",
    "cp","CP","生图","造型","晚会","颁奖","嘉宾","舞台","专辑","单曲","巡演","见面会","签售"]

func isEntertainment(word: String, flagDesc: String) -> Bool {
    if entertainmentCategories.contains(flagDesc) { return true }
    return entertainmentKeywords.contains { word.contains($0) }
}

func fmtHeat(_ n: Int) -> String {
    n >= 10000 ? "\(n / 10000)万" : "\(n)"
}

@MainActor
final class HotViewModel: ObservableObject {
    @Published var weibo: [HotItem] = []
    @Published var dongqiudi: [HotItem] = []
    @Published var updatedAt: Date?
    @Published var errorText: String?
    @Published var loading = false

    private let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    func refresh() async {
        if loading { return }
        loading = true
        defer { loading = false }
        var errors: [String] = []
        do { weibo = try await fetchWeibo() } catch { errors.append("微博获取失败") }
        do { dongqiudi = try await fetchDongqiudi() } catch { errors.append("懂球帝获取失败") }
        if errors.isEmpty {
            errorText = nil
            updatedAt = Date()
        } else {
            errorText = errors.joined(separator: "；") + "，显示上次数据"
            if updatedAt == nil { updatedAt = Date() }
        }
    }

    private func getJSON(_ urlString: String, referer: String) async throws -> Any {
        var req = URLRequest(url: URL(string: urlString)!)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        req.timeoutInterval = 15
        let (data, _) = try await URLSession.shared.data(for: req)
        return try JSONSerialization.jsonObject(with: data)
    }

    private func fetchWeibo() async throws -> [HotItem] {
        let root = try await getJSON("https://weibo.com/ajax/side/hotSearch",
                                     referer: "https://weibo.com/") as? [String: Any]
        let realtime = (root?["data"] as? [String: Any])?["realtime"] as? [[String: Any]] ?? []
        var items: [HotItem] = []
        for it in realtime {
            let word = (it["word"] as? String) ?? (it["note"] as? String) ?? ""
            let isAd = (it["is_ad"] as? NSNumber)?.boolValue ?? false
            if isAd || word.isEmpty { continue }
            let encoded = word.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? word
            let container = "100103type=1&q=\(word)"
                .addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            items.append(HotItem(
                rank: (it["realpos"] as? NSNumber)?.intValue ?? items.count + 1,
                title: word,
                heat: (it["num"] as? NSNumber)?.intValue ?? 0,
                label: (it["label_name"] as? String) ?? "",
                meta: fmtHeat((it["num"] as? NSNumber)?.intValue ?? 0),
                isFootball: footballKeywords.contains { word.contains($0) },
                isEntertainment: isEntertainment(word: word,
                                                 flagDesc: (it["flag_desc"] as? String) ?? ""),
                appURL: URL(string: "sinaweibo://searchall?q=\(encoded)"),
                webURL: URL(string: "https://m.weibo.cn/search?containerid=\(container)")))
        }
        return items
    }

    private func fetchDongqiudi() async throws -> [HotItem] {
        let root = try await getJSON(
            "https://api.dongqiudi.com/app/tabs/iphone/1.json?mark=gif&version=576",
            referer: "https://www.dongqiudi.com/") as? [String: Any]
        let articles = root?["articles"] as? [[String: Any]] ?? []
        var items: [HotItem] = []
        for a in articles {
            let title = ((a["title"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            let isAd = ((a["is_business_ad"] as? NSNumber)?.boolValue ?? false)
                || ((a["is_brand"] as? NSNumber)?.boolValue ?? false)
            let category = (a["category"] as? String) ?? ""
            if title.isEmpty || isAd { continue }
            if !category.isEmpty && category != "足球" { continue }
            let id = (a["id"] as? NSNumber)?.intValue ?? 0
            let scheme = (a["scheme"] as? String) ?? ""
            let appURL = scheme.hasPrefix("dongqiudi://")
                ? URL(string: scheme)
                : URL(string: "dongqiudi:///news/\(id)")
            let share = (a["share"] as? String) ?? "https://www.dongqiudi.com/article/\(id)"
            let comments = (a["comments_total"] as? NSNumber)?.intValue ?? 0
            let created = (a["created_at"] as? String) ?? ""
            let time = created.count >= 16 ? String(created.dropFirst(11).prefix(5)) : ""
            let isTop = (a["top"] as? NSNumber)?.boolValue ?? false
            items.append(HotItem(
                rank: items.count + 1,
                title: title,
                heat: comments,
                label: isTop ? "置顶" : "",
                meta: time.isEmpty ? "\(comments)评" : "\(time) · \(comments)评",
                isFootball: true,
                isEntertainment: false,
                appURL: appURL,
                webURL: URL(string: share)))
        }
        return items
    }
}

func openItem(_ item: HotItem) {
    if let app = item.appURL {
        UIApplication.shared.open(app, options: [:]) { ok in
            if !ok, let web = item.webURL {
                DispatchQueue.main.async { UIApplication.shared.open(web) }
            }
        }
    } else if let web = item.webURL {
        UIApplication.shared.open(web)
    }
}

struct ContentView: View {
    @StateObject private var vm = HotViewModel()
    @State private var source: Source = .weibo
    @AppStorage("hideEntertainment") private var hideEntertainment = true

    private var shownWeibo: [HotItem] {
        let filtered = hideEntertainment ? vm.weibo.filter { !$0.isEntertainment } : vm.weibo
        return Array(filtered.prefix(30))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $source) {
                    ForEach(Source.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                if source == .weibo {
                    Toggle("隐藏内娱", isOn: $hideEntertainment)
                        .font(.subheadline)
                        .padding(.horizontal)
                        .padding(.bottom, 4)
                }
                if let err = vm.errorText {
                    Text(err).font(.footnote).foregroundStyle(.orange)
                        .padding(.horizontal).padding(.bottom, 4)
                }

                List(source == .weibo ? shownWeibo : vm.dongqiudi) { item in
                    Button { openItem(item) } label: { row(item) }
                        .buttonStyle(.plain)
                        .listRowBackground(item.isFootball && source == .weibo
                            ? Color.green.opacity(0.10) : Color.clear)
                }
                .listStyle(.plain)
                .refreshable { await vm.refresh() }
                .overlay {
                    if vm.loading && vm.weibo.isEmpty && vm.dongqiudi.isEmpty {
                        ProgressView("加载中…")
                    }
                }
            }
            .navigationTitle("热点聚合")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let t = vm.updatedAt {
                        Text("更新 \(t.formatted(date: .omitted, time: .shortened))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await vm.refresh() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task { await vm.refresh() }
        }
    }

    @ViewBuilder
    private func row(_ item: HotItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(item.rank)")
                .font(.headline)
                .foregroundStyle(source == .weibo ? Color.red : Color.green)
                .frame(minWidth: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if item.isFootball && source == .weibo { Text("⚽") }
                    Text(item.title).font(.body).multilineTextAlignment(.leading)
                    if !item.label.isEmpty {
                        Text(item.label)
                            .font(.caption2).bold()
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(item.label == "置顶" ? Color.green : Color.pink)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            Spacer()
            Text(item.meta).font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }
}

@main
struct HotApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
