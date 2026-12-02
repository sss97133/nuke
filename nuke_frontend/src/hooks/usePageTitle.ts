import { useEffect } from 'react';
import { useLocation } from 'react-router-dom';
import { canonicalVehicleTitle } from '../pages/vehicle-profile/canonicalDisplayName';

/** Canonical app origin for QR codes and share links — vehicle profile URLs should point here. */
export const CANONICAL_APP_ORIGIN = 'https://nuke.ag';

/**
 * Build the canonical vehicle profile URL for QR codes and sharing.
 * Always uses nuke.ag so printed QRs and links don't break when the app is opened from another origin.
 */
export function getVehicleProfileUrl(vehicleId: string): string {
  return `${CANONICAL_APP_ORIGIN}/vehicle/${vehicleId}`;
}

/**
 * Hook to manage page titles dynamically
 * 
 * Usage:
 *   usePageTitle('My Page Title');
 *   usePageTitle(() => vehicle ? `${vehicle.year} ${vehicle.make} ${vehicle.model}` : 'Loading...');
 */
export function usePageTitle(title: string | (() => string)) {
  const location = useLocation();

  useEffect(() => {
    const resolvedTitle = typeof title === 'function' ? title() : title;
    if (resolvedTitle) {
      document.title = resolvedTitle === 'Nuke' ? 'Nuke' : `${resolvedTitle} | Nuke`;
    }
    // Canonical URL: use nuke.ag for vehicle profile so QR codes and share links always point to the main site
    let link = document.querySelector('link[rel="canonical"]') as HTMLLinkElement | null;
    if (!link) {
      link = document.createElement('link');
      link.rel = 'canonical';
      document.head.appendChild(link);
    }
    const pathname = location.pathname;
    const isVehicleProfile = /^\/vehicle\/[0-9a-f-]{36}$/i.test(pathname);
    link.href = isVehicleProfile ? `${CANONICAL_APP_ORIGIN}${pathname}` : window.location.origin + pathname;
  }, [title, location.pathname]);
}

/**
 * Utility to generate vehicle page title from vehicle data
 */
export function getVehicleTitle(vehicle: {
  year?: number | null;
  make?: string | null;
  model?: string | null;
  normalized_model?: string | null;
  trim?: string | null;
  series?: string | null;
  transmission?: string | null;
  transmission_model?: string | null;
  listing_title?: string | null;
  bat_listing_title?: string | null;
  description?: string | null;
  body_style?: string | null;
  listing_kind?: string | null;
} | null): string {
  if (!vehicle) {
    return 'Vehicle Profile';
  }

  const listingKind = String(vehicle.listing_kind ?? '').trim().toLowerCase();
  const listingTitle = String(vehicle.listing_title ?? '').trim();
  const make = String(vehicle.make ?? '').trim();
  const model = String(vehicle.model ?? '').trim();
  const isPlaceholderIdentity = (() => {
    const m = make.toLowerCase();
    const mo = model.toLowerCase();
    return (
      !make ||
      !model ||
      m === 'n/a' ||
      m === 'na' ||
      m === 'unknown' ||
      mo === 'n/a' ||
      mo === 'na' ||
      mo === 'unknown'
    );
  })();

  // For non-vehicle lots (parts/tools/memorabilia), prefer the source listing title.
  if (listingKind === 'non_vehicle_item' && listingTitle) {
    return listingTitle;
  }
  // If our year/make/model identity is obviously placeholder/polluted, prefer listing_title.
  if (isPlaceholderIdentity && listingTitle) {
    return listingTitle;
  }

  const title = canonicalVehicleTitle(vehicle, {
    listingTitle: listingTitle || null,
    batListingTitle: String(vehicle.bat_listing_title ?? '').trim() || null,
    description: String(vehicle.description ?? '').trim() || null,
    bodyStyle: vehicle.body_style ?? null,
  });
  if (!title) return 'Vehicle Profile';

  // Browser tabs typically show ~60 chars before truncating; with " | Nuke" suffix that's ~52.
  const MAX_TAB_LENGTH = 55;
  if (title.length <= MAX_TAB_LENGTH) return title;
  // If the canonical name is long, drop trailing words rather than the listing trim.
  const words = title.split(/\s+/);
  while (words.length > 3 && words.join(' ').length > MAX_TAB_LENGTH) words.pop();
  return words.join(' ') || title;
}

/**
 * Utility to generate page title from route
 * Used as fallback when page doesn't set its own title
 */
export function getTitleFromRoute(pathname: string): string {
  // Remove leading slash and split
  const segments = pathname.split('/').filter(Boolean);
  
  if (segments.length === 0) {
    return 'Nuke';
  }

  const [first, second, third] = segments;

  // Homepage
  if (first === '' || first === undefined) {
    return 'Nuke';
  }

  // Vehicle routes
  if (first === 'vehicle') {
    if (second === 'add') {
      return 'Add Vehicle';
    }
    if (second === 'list' || second === undefined) {
      return 'Vehicles';
    }
    if (third === 'edit') {
      return 'Edit Vehicle';
    }
    if (third === 'mailbox') {
      return 'Vehicle Mailbox';
    }
    if (third === 'wiring') {
      return 'Wiring Plan';
    }
    if (third === 'work' || third === 'jobs') {
      return 'Vehicle Work';
    }
    // Vehicle profile (second is vehicleId)
    return 'Vehicle Profile';
  }

  // Organization routes
  if (first === 'org') {
    if (second === 'create') {
      return 'Create Organization';
    }
    if (second === 'dashboard') {
      return 'Dashboard';
    }
    return 'Organization';
  }

  // Dealer routes
  if (first === 'dealer') {
    return 'Dealer';
  }

  // Admin routes
  if (first === 'admin') {
    if (second === 'database-audit') {
      return 'Database Audit';
    }
    if (second === 'data-diagnostic') {
      return 'Data Diagnostic';
    }
    if (second === 'test-contributions') {
      return 'Test Contributions';
    }
    return 'Admin';
  }

  // Marketplace routes
  if (first === 'market') {
    return 'Marketplace';
  }

  // Auth routes
  if (first === 'login') {
    return 'Login';
  }
  if (first === 'reset-password') {
    return 'Reset Password';
  }

  // Static pages
  if (first === 'about') {
    return 'About';
  }
  if (first === 'privacy') {
    return 'Privacy Policy';
  }
  if (first === 'terms') {
    return 'Terms of Service';
  }
  if (first === 'data-deletion') {
    return 'Data Deletion';
  }

  // Legacy routes
  if (first === 'profile') {
    return 'Profile';
  }
  if (first === 'capsule') {
    return 'Capsule';
  }
  if (first === 'library') {
    return 'Library';
  }
  if (first === 'auctions') {
    return 'Auctions';
  }
  if (first === 'notifications') {
    return 'Notifications';
  }
  if (first === 'claim-identity') {
    return 'Claim Identity';
  }

  // Default: capitalize first segment
  return first.charAt(0).toUpperCase() + first.slice(1).replace(/-/g, ' ');
}

