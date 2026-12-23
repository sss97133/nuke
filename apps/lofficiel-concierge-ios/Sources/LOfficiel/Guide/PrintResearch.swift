import SwiftUI
import Supabase

/// The signed-in reader can request the tools their organizations assigned.
/// The reader can still inspect the print when that lookup is unavailable.
struct PrintResearch: View {
    let term:String
    let pages:[MagazineService.Appearance]
    @EnvironmentObject private var session:SessionStore
    @Environment(\.scenePhase) private var phase
    @State private var showing = false
    @State private var account = false
    @State private var reports:[ArchiveResearch.Tool:ArchiveResearch.Summary]?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        let user = session.isSignedIn ? ConciergeService.currentUserId : nil
        DisclosureGroup("Brand research",isExpanded:$showing) {
            VStack(alignment:.leading,spacing:9) {
                if user == nil {
                    Text("Sign in to check the tools your organization has assigned to you.")
                } else if failed {
                    Button("Check access again") { attempt += 1 }
                } else if let reports {
                    if reports.isEmpty { Text("No research tools assigned for this brand and edition.") }
                    if let c = reports[.coverage] {
                        Eyebrow("Brand coverage")
                        Text("\(c.pages) pages with product or brand context across \(c.issues) issues. \(c.printed) have printed evidence.")
                    }
                    if let p = reports[.placement] {
                        Eyebrow("Indexed product pages")
                        Text("\(p.editorial) editorial · \(p.ad) advertising · \(p.unresolved) unclassified")
                        Text("Only product references linked to the same indexed page qualify. Page labels don’t establish payment.").foregroundStyle(.secondary)
                    }
                } else { ProgressView("Checking access…") }
                Button(user == nil ? "Sign in" : "Account") { account = true }.frame(minHeight:44)
            }.font(.subheadline).frame(maxWidth:.infinity,alignment:.leading).padding(.top,8)
        }
        .font(.subheadline.weight(.medium))
        .accessibilityIdentifier("archive.research")
        .sheet(isPresented:$account) { SignInView() }
        .task(id:Request(user:user,visible:showing && phase == .active && !account,retry:attempt)) {
            reports = nil
            failed = false
            guard showing, !account, phase == .active, let user else { return }
            do {
                let access = try await research(user:user)
                guard !Task.isCancelled, user == ConciergeService.currentUserId else { return }
                reports = access
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
    private struct Request:Equatable {
        let user:String?
        let visible:Bool
        let retry:Int
    }

    private func research(user:String) async throws -> [ArchiveResearch.Tool:ArchiveResearch.Summary] {
        let client = ConciergeService.client
        let roles:[ArchiveResearch.Membership] = try await client.from("business_user_roles")
            .select("user_id,business_id,status,permissions,start_date,end_date")
            .eq("user_id",value:user).eq("status",value:"active").execute().value
        let keys = Set(roles.flatMap { $0.permissions ?? [] })
        var brands:[ArchiveResearch.Brand] = []
        var files:[ArchiveResearch.Publication] = []
        if ArchiveResearch.Tool.allCases.contains(where:{ keys.contains($0.key("brand")) }),
           let pattern = MagazineService.PrintName(term).pattern {
            let rows = try await MagazineService.restGET("organization_brands",query:[
                .init(name:"select",value:"brand_name,brand_organization_id"),
                .init(name:"brand_name",value:"imatch.^" + pattern + "$"),
                .init(name:"limit",value:"100")])
            if rows.count < 100 {
                brands = try JSONDecoder().decode([ArchiveResearch.Brand].self,from:JSONSerialization.data(withJSONObject:rows))
            }
        }
        if ArchiveResearch.Tool.allCases.contains(where:{ keys.contains($0.key("publisher")) }) {
            let ids = Set(pages.flatMap { $0.placements.map(\.publicationID) })
            files = try await client.from("publications").select("id,organization_id")
                .in("id",values:Array(ids)).execute().value
        }
        let today = String(Date.now.ISO8601Format().prefix(10))
        return ArchiveResearch.summarize(pages,term:term,user:user,day:today,roles:roles,brands:brands,publications:files)
    }
}
