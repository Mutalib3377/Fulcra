/**
 * App-wide constants. Change the product name or domain here only.
 */
export const APP_NAME = 'Fulcra';

/** Production root domain. */
export const DEFAULT_ROOT_DOMAIN = 'fulcra.online';

/** Subdomain used for the owner dashboard (app.fulcra.online). */
export const DASHBOARD_SUBDOMAIN = 'app';

/**
 * Subdomains that a business can never take as its store address.
 */
/**
 * Names a seller cannot pick for their store: our own hosts, plus names that already have their
 * own DNS records (photos on R2, email sending through Resend), which would win over the
 * wildcard `*` record and never reach the store.
 */
export const RESERVED_SUBDOMAINS = [
  'app',
  'www',
  'api',
  'admin',
  'widget',
  'media',
  'send',
  'rsend',
  'mail',
  'email',
  'status',
  'help',
  'support',
  'blog',
  'docs',
] as const;

export type ReservedSubdomain = (typeof RESERVED_SUBDOMAINS)[number];

export function isReservedSubdomain(value: string): value is ReservedSubdomain {
  return (RESERVED_SUBDOMAINS as readonly string[]).includes(value.toLowerCase());
}

/** Money is stored as integer kobo. ₦1 = 100 kobo. */
export const KOBO_PER_NAIRA = 100;

export const CURRENCY = 'NGN';
export const LOCALE = 'en-NG';

/** What a business sells. Stored as a Postgres enum (see packages/db). */
export const BUSINESS_CATEGORIES = ['fashion', 'beauty', 'food', 'gadgets', 'other'] as const;
export type BusinessCategory = (typeof BUSINESS_CATEGORIES)[number];
