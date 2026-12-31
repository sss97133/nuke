// src/routes/DomainRoutes.tsx
import React, { Suspense } from 'react';
import { Routes, Route, Navigate } from 'react-router-dom';
import { ProtectedRoute } from '../components/auth/ProtectedRoute';
import RouteOpening from '../components/layout/RouteOpening';
import { warmJobRoute } from '../pages/jobs/jobWarm';

// Static pages (footer/legal) — lazy-loaded since rarely visited
const About = React.lazy(() => import('../pages/About'));
const Methodology = React.lazy(() => import('../pages/Methodology'));
const Grades = React.lazy(() => import('../pages/Grades'));
// Public resale set: cars bought, worked on and sold again on BaT, from the worth_it_cars reader
const WorthIt = React.lazy(() => import('../pages/worth-it/WorthIt'));
// Public paste-a-listing check (T8): one BaT link in, one card out, from the public advisor scope
const CheckPage = React.lazy(() => import('../pages/check/CheckPage'));
const NotFound = React.lazy(() => import('../pages/NotFound'));
const PrivacyPolicy = React.lazy(() => import('../pages/PrivacyPolicy'));
const TermsOfService = React.lazy(() => import('../pages/TermsOfService'));
const DataDeletion = React.lazy(() => import('../pages/DataDeletion'));
const EULA = React.lazy(() => import('../pages/EULA'));
const Extension = React.lazy(() => import('../pages/Extension'));

// Search: lazy-loaded (chunk retry logic in main.tsx handles failures)
const Search = React.lazy(() => import('../pages/Search'));
const ModelGroup = React.lazy(() => import('../pages/ModelGroup'));
const BrowseVehicles = React.lazy(() => import('../pages/BrowseVehicles'));
const LiveFloor = React.lazy(() => import('../live/LiveFloor'));
// Cohort terminal — Bloomberg-for-a-cohort (year-make-model landing)
const CohortTerminal = React.lazy(() => import('../pages/CohortTerminal'));
const CohortHub = React.lazy(() => import('../pages/CohortHub'));
// Deal read — a marketplace ask placed on the cohort's BaT sales record
const DealRead = React.lazy(() => import('../pages/DealRead'));
// R&D: white-label / "make this my app" showroom
const BrandStudio = React.lazy(() => import('../pages/BrandStudio'));
const Valuation = React.lazy(() => import('../pages/Valuation'));
const McpAdvisor = React.lazy(() => import('../pages/McpAdvisor'));
const UseCase = React.lazy(() => import('../pages/UseCase'));
const Compare = React.lazy(() => import('../pages/Compare'));
const SourcesBoard = React.lazy(() => import('../pages/market/SourcesBoard'));
// Stacks: a page per stack, a path through the nine layers (case ledger §13.2)
const StacksIndex = React.lazy(() => import('../pages/stacks/StacksIndex'));
const OrderBookStack = React.lazy(() => import('../pages/stacks/OrderBookStack'));


// Lazy load domain modules
const VehicleRoutes = React.lazy(() => import('./modules/vehicle/routes'));
// Local-first user-centric vehicle view — reads files, not Supabase
const LocalVehicle = React.lazy(() => import('../pages/LocalVehicle'));
const LocalDiscover = React.lazy(() => import('../pages/LocalDiscover'));
const OrganizationRoutes = React.lazy(() => import('./modules/organization/routes'));
const DealerRoutes = React.lazy(() => import('./modules/dealer/routes'));
const AdminRoutes = React.lazy(() => import('./modules/admin/routes'));
const MarketplaceRoutes = React.lazy(() => import('./modules/marketplace/routes'));
const PublishingRoutes = React.lazy(() => import('./modules/publishing/routes'));
const FinanceDashboard = React.lazy(() => import('../pages/publishing/FinanceDashboard'));

// Auth / callbacks (still referenced by many pages/components)
const Login = React.lazy(() => import('../components/auth/Login'));
const OAuthCallback = React.lazy(() => import('../components/auth/OAuthCallback'));
const ResetPassword = React.lazy(() => import('../pages/ResetPassword'));
const DropboxCallback = React.lazy(() => import('../pages/DropboxCallback'));

// Tech capture (photo pipeline)
const TechCapture = React.lazy(() => import('../pages/TechCapture'));
const TechShareUpload = React.lazy(() => import('../pages/TechCapture'));

// Curation and receipts
const CurationQueue = React.lazy(() => import('../pages/CurationQueue'));
const UnlinkedReceipts = React.lazy(() => import('../pages/UnlinkedReceipts'));

// Investor Offering Portal (Data Room) — kept for business/fundraising
// InvestorOffering removed — feature retired

// Business management
const BusinessSettings = React.lazy(() => import('../pages/BusinessSettings'));
const QuickBooksCallback = React.lazy(() => import('../pages/QuickBooksCallback'));
const RestorationIntake = React.lazy(() => import('../pages/RestorationIntake'));

// User Profile v2 — two-column workspace
const UserProfile = React.lazy(() => import('../pages/UserProfile'));

// Legacy pages (still used by navigation components)
const Capture = React.lazy(() => import('../pages/Capture'));
const CaptureLedger = React.lazy(() => import('../pages/CaptureLedger'));
const Capsule = React.lazy(() => import('../pages/Capsule'));
const Library = React.lazy(() => import('../pages/Library'));
const AuctionMarketplace = React.lazy(() => import('../pages/AuctionMarketplace'));
const CreateAuctionListing = React.lazy(() => import('../components/auction/CreateAuctionListing'));
const AuctionListing = React.lazy(() => import('../pages/AuctionListing'));
const Notifications = React.lazy(() => import('../pages/Notifications'));
const ClaimExternalIdentity = React.lazy(() => import('../pages/ClaimExternalIdentity'));
const BaTMembers = React.lazy(() => import('../pages/BaTMembers'));
const InvoiceManager = React.lazy(() => import('../pages/InvoiceManager'));
const WorkOrderStatement = React.lazy(() => import('../pages/WorkOrderStatement'));
// Job loop: open requests board (public) and the signed-in work console
const JobsBoard = React.lazy(() => import('../pages/jobs/JobsBoard'));
const WorkPage = React.lazy(() => import('../pages/jobs/WorkPage'));
const ProviderSetupPage = React.lazy(() => import('../pages/provider-setup/ProviderSetupPage'));
const ImportDataPage = React.lazy(() => import('../pages/ImportDataPage'));
const PhotoSyncPage = React.lazy(() => import('../pages/PhotoSyncPage'));
const DailyDebrief = React.lazy(() => import('../pages/DailyDebrief'));

// Feed v2 now promoted to main feed (served via HomePage feed tab)

// Acquisition Pipeline
const AcquisitionPipeline = React.lazy(() => import('../pages/AcquisitionPipeline'));

// Sell Dashboard
const SellDashboard = React.lazy(() => import('../pages/SellDashboard'));

// Team Inbox
const TeamInbox = React.lazy(() => import('../pages/TeamInbox'));

const SettingsHubPage = React.lazy(() => import('../pages/settings/SettingsHubPage'));
const ResearchActivityPage = React.lazy(() => import('../pages/settings/ResearchActivityPage'));
const ConnectedInstagram = React.lazy(() => import('../pages/ConnectedInstagram'));
const ApiKeysPage = React.lazy(() => import('../pages/settings/ApiKeysPage'));
const AIAccessPage = React.lazy(() => import('../pages/settings/AIAccessPage'));
const ConnectedAgentsPage = React.lazy(() => import('../pages/settings/ConnectedAgentsPage'));
const AnalysisSettingsPage = React.lazy(() => import('../pages/settings/AnalysisSettingsPage'));
const PipelineVisualizer = React.lazy(() => import('../pages/PipelineVisualizer'));
// WebhooksPage removed 2026-07-12 (8e90e7ba5): feature 404'd at the DB layer
// (webhook_endpoints/deliveries never migrated); page + edge fn deleted.
const UsageDashboardPage = React.lazy(() => import('../pages/settings/UsageDashboardPage'));
const DevelopersPage = React.lazy(() => import('../pages/developers'));
const ApiLanding = React.lazy(() => import('../pages/ApiLanding'));
const DeveloperSignup = React.lazy(() => import('../pages/DeveloperSignup'));
const DeveloperDashboard = React.lazy(() => import('../pages/DeveloperDashboard'));

// Transfer party page (buyer/seller, no auth required)
const TransferPartyPage = React.lazy(() => import('../pages/TransferPartyPage'));

// Build Coordinator dashboard (public, vehicle-scoped)
const BuildDashboard = React.lazy(() => import('../pages/BuildDashboard'));

// Jobs and providers — open job path readers; party money and personal fields withheld at the source
// The job path read starts while JobPage's chunk downloads (pages/jobs/jobWarm.ts); JobPage takes it once.
const JobPage = React.lazy(() => {
  if (typeof window !== 'undefined') warmJobRoute(window.location.pathname);
  return import('../pages/jobs/JobPage');
});
// Parts to buy for a job: listings approved for its parts, one link each to eBay (work_order_operations_read)
const JobPartsHandoff = React.lazy(() => import('../pages/jobs/JobPartsHandoff'));
const ProviderProfilePage = React.lazy(() => import('../pages/providers/ProviderProfilePage'));
const MessagesPage = React.lazy(() => import('../pages/messages/MessagesPage'));
const SupplierInvitePage = React.lazy(() => import('../pages/orgs/SupplierInvitePage'));
const MarketHealthPage = React.lazy(() => import('../pages/work/MarketHealthPage'));
const ContactThreadPage = React.lazy(() => import('../pages/messages/MessagesPage').then(m => ({ default: m.ContactThreadPage })));

// Public projections — journal index + day page
const JournalIndex = React.lazy(() => import('../pages/journal/JournalIndex'));
const JournalPage = React.lazy(() => import('../pages/journal/JournalPage'));

// Public intake — Janitor drain (first ship: note event type only)
const IntakePage = React.lazy(() => import('../pages/intake/IntakePage'));
// Live intake — owner watches the BYOK fleet burn fill the timeline
const LiveIntakeScreen = React.lazy(() => import('../pages/intake/LiveIntakeScreen'));

export const DomainRoutes = () => {
  return (
    <Suspense fallback={<RouteOpening />}>
      <Routes>

        {/* ── Auth ──────────────────────────────────────────────────────── */}
        <Route path="/login" element={<Login />} />
        <Route path="/signup" element={<Login />} />
        <Route path="/auth" element={<Navigate to="/login" replace />} />
        <Route path="/auth/callback" element={<OAuthCallback />} />
        <Route path="/reset-password" element={<ResetPassword />} />
        <Route path="/dropbox-callback" element={<DropboxCallback />} />

        {/* ── Static / legal ────────────────────────────────────────────── */}
        <Route path="/about" element={<About />} />
        <Route path="/methodology" element={<Methodology />} />
        <Route path="/worth-it" element={<WorthIt />} />
        <Route path="/grades" element={<Grades />} />
        <Route path="/compare" element={<Compare />} />
        <Route path="/compare/:slug" element={<Compare />} />
        <Route path="/alternatives" element={<Compare />} />
        <Route path="/check" element={<CheckPage />} />
        <Route path="/privacy" element={<PrivacyPolicy />} />
        <Route path="/terms" element={<TermsOfService />} />
        <Route path="/eula" element={<EULA />} />
        <Route path="/extension" element={<Extension />} />
        <Route path="/data-deletion" element={<DataDeletion />} />

        {/* ── R&D: white-label "make this my app" showroom ──────────────── */}
        <Route path="/brand-studio" element={<BrandStudio />} />

        {/* Local-first user views — no Supabase, works offline */}
        <Route path="/my/discover" element={<LocalDiscover />} />
        <Route path="/my/:slug" element={<LocalVehicle />} />

        {/* ── Domain Modules ────────────────────────────────────────────── */}
        {/* Vehicle + Organization modules have internal ProtectedRoute gates */}
        <Route path="/vehicle/*" element={<VehicleRoutes />} />
        <Route path="/org/*" element={<OrganizationRoutes />} />
        {/* Dealer module: all routes protected (handled inside the module) */}
        <Route path="/dealer/*" element={<DealerRoutes />} />
        {/* Admin module: RequireAdmin gate inside the module */}
        <Route path="/admin/*" element={<AdminRoutes />} />
        {/* Marketplace: mix of public + protected (handled inside the module) */}
        <Route path="/market/*" element={<MarketplaceRoutes />} />
        {/* Publishing: editorial production, publications, credits — separate from vehicles */}
        <Route path="/publishing/*" element={<PublishingRoutes />} />
        <Route path="/accounting" element={<ProtectedRoute><FinanceDashboard /></ProtectedRoute>} />

        {/* ── Legacy Route Compatibility Shims ─────────────────────────── */}
        <Route path="/vehicles" element={<Navigate to="/vehicle/list" replace />} />
        <Route path="/add-vehicle" element={<Navigate to="/vehicle/add" replace />} />
        <Route path="/dashboard" element={<Navigate to="/org/dashboard" replace />} />
        <Route path="/organizations" element={<Navigate to="/org" replace />} />
        <Route path="/shops" element={<Navigate to="/org" replace />} />
        <Route path="/shops/onboarding" element={<Navigate to="/org/create" replace />} />
        <Route path="/shops/new" element={<Navigate to="/org/create" replace />} />
        <Route path="/database-audit" element={<Navigate to="/admin/database-audit" replace />} />
        <Route path="/data-diagnostic" element={<Navigate to="/admin/data-diagnostic" replace />} />


        {/* ── Public pages ─────────────────────────────────────────────── */}
        {/* /feed-v2 promoted to main feed tab — redirect for any bookmarks */}
        <Route path="/feed-v2" element={<Navigate to="/?tab=feed" replace />} />

        {/* Search + Browse + Map: public */}
        <Route path="/search" element={<Search />} />
        <Route path="/group/:key" element={<ModelGroup />} />
        <Route path="/cohort" element={<CohortHub />} />
        <Route path="/cohort/:make" element={<CohortHub />} />
        <Route path="/cohort/:make/:model" element={<CohortHub />} />
        <Route path="/cohort/:make/:model/:year" element={<CohortTerminal />} />
        <Route path="/deal/:vehicleId" element={<DealRead />} />
        <Route path="/browse" element={<BrowseVehicles />} />
        <Route path="/live" element={<LiveFloor />} />
        <Route path="/sources" element={<SourcesBoard />} />
        <Route path="/sources/:source" element={<SourcesBoard />} />
        <Route path="/valuation" element={<Valuation />} />
        <Route path="/mcp-advisor" element={<McpAdvisor />} />
        <Route path="/use" element={<UseCase />} />
        <Route path="/use/:slug" element={<UseCase />} />
        <Route path="/stacks" element={<StacksIndex />} />
        <Route path="/stacks/order-book/:vehicleId" element={<OrderBookStack />} />
        {/* Public auction listings */}
        <Route path="/auctions" element={<AuctionMarketplace />} />
        <Route path="/auction/:listingId" element={<AuctionListing />} />
        <Route path="/listings/:listingId" element={<AuctionListing />} />
        {/* Community pages — moved to protected routes below */}
        {/* Public profile views (with userId = public; without = own profile, guarded below) */}
        <Route path="/profile/:userId" element={<UserProfile />} />
        <Route path="/profile/external/:externalIdentityId" element={<UserProfile />} />
        {/* Canonical handle-based user binding (frontend-doctrine §2a primary surface) */}
        <Route path="/u/:handle" element={<UserProfile />} />
        {/* Jobs (work orders) and provider work records — public, read-first; Signs only where the server offers them */}
        <Route path="/jobs/:workOrderId" element={<JobPage />} />
        <Route path="/jobs/:workOrderId/parts" element={<JobPartsHandoff />} />
        <Route path="/providers/actor/:actorId" element={<ProviderProfilePage />} />
        <Route path="/providers/:handle" element={<ProviderProfilePage />} />
        {/* Statement: work_order_statement_read is open data; payments stay party-only from the server */}
        <Route path="/work-orders/statement" element={<WorkOrderStatement />} />
        {/* A business opens the invite a customer shared (create_supplier_invite share_path); sign-in happens on the page */}
        <Route path="/supplier-invite/:token" element={<SupplierInvitePage />} />
        {/* The job marketplace forming: job_market_health_read aggregates, public */}
        <Route path="/work/market" element={<MarketHealthPage />} />
        <Route path="/invite/:token" element={<SupplierInvitePage />} />
        {/* Investor offering / data room — semi-public fundraising page */}
        {/* Docs / developers landing */}
        <Route path="/developers" element={<DevelopersPage />} />
        <Route path="/docs" element={<DevelopersPage />} />
        <Route path="/docs/api" element={<DevelopersPage />} />
        <Route path="/docs/*" element={<DevelopersPage />} />
        <Route path="/api" element={<ApiLanding />} />
        <Route path="/api/landing" element={<ApiLanding />} />
        <Route path="/developers/signup" element={<DeveloperSignup />} />
        {/* Transfer party page — public, token-accessible */}
        <Route path="/t/:transferId" element={<TransferPartyPage />} />
        {/* Build Coordinator dashboard — public, vehicle-scoped */}
        <Route path="/builds/:vehicleId" element={<BuildDashboard />} />
        {/* Open requests looking for a technician, inspector, tool or shop space */}
        <Route path="/jobs" element={<JobsBoard />} />
        {/* Public projections — journal index + day page */}
        <Route path="/journal" element={<JournalIndex />} />
        <Route path="/journal/:date" element={<JournalPage />} />
        {/* Public intake — Janitor drain (first ship: note event type only) */}
        <Route path="/intake" element={<IntakePage />} />
        {/* Live intake — fleet burn watch (kept off /intake: that route is the
            Janitor-drain note form and login returnUrl target) */}
        <Route path="/intake/live" element={<LiveIntakeScreen />} />
        {/* Treemap browse experience — preserved at /explore after F6 moved */}
        {/* the homepage to the Janitor-drain intake variant. */}
        <Route path="/explore" element={<Navigate to="/?force_treemap=1" replace />} />
        {/* Tech capture, restoration intake, work orders — moved to protected routes below */}

        {/* ── Hub convenience redirects → homepage tabs ─────────────────── */}
        <Route path="/garage" element={<Navigate to="/?tab=garage" replace />} />
        {/* /map is the standalone county listing map in App.tsx (no AppLayout chrome). */}
        <Route path="/feed" element={<Navigate to="/?tab=feed" replace />} />

        {/* ── Protected routes (require sign-in) ───────────────────────── */}
        <Route element={<ProtectedRoute />}>
          {/* Own profile (no userId = current user's profile) */}
          <Route path="/profile" element={<UserProfile />} />

          {/* Personal workspace */}
          <Route path="/capture" element={<Capture />} />
          <Route path="/capture/ledger" element={<CaptureLedger />} />
          <Route path="/library" element={<Library />} />
          <Route path="/capsule" element={<Capsule />} />
          <Route path="/notifications" element={<Notifications />} />
          <Route path="/debrief" element={<DailyDebrief />} />
          {/* The manual photo sorter is retired: photos file themselves; the capture ledger shows where each one landed or why it was held. */}
          <Route path="/inbox" element={<Navigate to="/capture/ledger" replace />} />
          <Route path="/photo-library" element={<Navigate to="/capture/ledger" replace />} />
          <Route path="/team-inbox" element={<TeamInbox />} />

          {/* Content / data management */}
          <Route path="/photos" element={<PhotoSyncPage />} />
          <Route path="/import" element={<ImportDataPage />} />
          <Route path="/invoices" element={<InvoiceManager />} />
          <Route path="/curation-queue" element={<CurationQueue />} />
          <Route path="/curation/queue" element={<Navigate to="/curation-queue" replace />} />
          <Route path="/review/ai-detections" element={<Navigate to="/curation-queue" replace />} />
          <Route path="/receipts/unlinked" element={<UnlinkedReceipts />} />

          {/* Auction creation */}
          <Route path="/auctions/create" element={<CreateAuctionListing />} />
          <Route path="/list-vehicle" element={<CreateAuctionListing />} />

          {/* Acquisition pipeline */}
          <Route path="/pipeline" element={<AcquisitionPipeline />} />
          <Route path="/acquisitions" element={<AcquisitionPipeline />} />

          {/* Sell dashboard */}
          <Route path="/sell" element={<SellDashboard />} />

          {/* Identity & social */}
          <Route path="/claim-identity" element={<ClaimExternalIdentity />} />

          {/* Internal tools (moved from public) */}
          <Route path="/bat-members" element={<BaTMembers />} />
          <Route path="/members" element={<BaTMembers />} />
          <Route path="/tech" element={<TechCapture />} />
          <Route path="/tech/upload" element={<TechShareUpload />} />
          <Route path="/restoration" element={<RestorationIntake />} />
          <Route path="/intake/restoration" element={<RestorationIntake />} />
          {/* Work console: signature queue and the viewer's jobs */}
          <Route path="/work" element={<WorkPage />} />
          <Route path="/messages" element={<MessagesPage />} />
          <Route path="/messages/:requestId" element={<ContactThreadPage />} />
          {/* Provider onboarding: suggested records, trade, area and hours, tools, client preview */}
          <Route path="/work/setup" element={<ProviderSetupPage />} />


          {/* Settings (protected) */}
          <Route element={<ProtectedRoute />}>
            <Route path="/settings" element={<SettingsHubPage />} />
            <Route path="/settings/research" element={<ResearchActivityPage />} />
            {/* Where instagram-connect's callback returns: the connected card, OK back to Settings. */}
            <Route path="/connected/instagram" element={<ConnectedInstagram />} />
            <Route path="/settings/api-keys" element={<ApiKeysPage />} />
            {/* Where the user brings their own compute for the in-app agent. */}
            <Route path="/settings/ai" element={<AIAccessPage />} />
            <Route path="/settings/connected-agents" element={<ConnectedAgentsPage />} />
            <Route path="/settings/analysis" element={<AnalysisSettingsPage />} />
            <Route path="/pipeline/analysis" element={<PipelineVisualizer />} />
            <Route path="/settings/usage" element={<UsageDashboardPage />} />
            <Route path="/developers/dashboard" element={<DeveloperDashboard />} />
            <Route path="/business/settings" element={<BusinessSettings />} />
            <Route path="/api/quickbooks/callback" element={<QuickBooksCallback />} />
          </Route>
        </Route>

        {/* ── Fallback: a path with no page says so, instead of landing on the board unannounced ── */}
        <Route path="*" element={<NotFound />} />
      </Routes>
    </Suspense>
  );
};
