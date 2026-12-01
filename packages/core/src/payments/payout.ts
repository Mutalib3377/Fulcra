import { schema, withTenant } from '@fulcra/db';
import { eq } from 'drizzle-orm';
import { z } from 'zod';
import { requireMember, type ActorContext } from '../members/access';
import { CoreError } from '../shared/errors';
import { getPaystackClient, PaystackError, type PaystackBank } from './paystack';

export type PayoutSettings = {
  configured: boolean;
  bankName: string | null;
  accountName: string | null;
  accountLast4: string | null;
};

export async function getPayoutSettings(actor: ActorContext): Promise<PayoutSettings> {
  return withTenant(actor.businessId, async (tx) => {
    await requireMember(tx, actor);
    const [b] = await tx
      .select({
        code: schema.businesses.paystackSubaccountCode,
        bankName: schema.businesses.payoutBankName,
        accountName: schema.businesses.payoutAccountName,
        last4: schema.businesses.payoutAccountLast4,
      })
      .from(schema.businesses)
      .limit(1);
    return {
      configured: Boolean(b?.code),
      bankName: b?.bankName ?? null,
      accountName: b?.accountName ?? null,
      accountLast4: b?.last4 ?? null,
    };
  });
}

let bankCache: { at: number; banks: PaystackBank[] } | null = null;

/** Nigerian banks Paystack can pay into (cached for a day). */
export async function listBanks(): Promise<PaystackBank[]> {
  if (bankCache && Date.now() - bankCache.at < 24 * 60 * 60 * 1000) return bankCache.banks;
  const banks = (await getPaystackClient().listBanks()).sort((a, b) =>
    a.name.localeCompare(b.name),
  );
  bankCache = { at: Date.now(), banks };
  return banks;
}

/** Tests only. */
export function clearBankCache(): void {
  bankCache = null;
}

export const payoutAccountInput = z.object({
  bankCode: z.string().trim().min(1, 'Choose your bank.').max(20),
  accountNumber: z
    .string()
    .trim()
    .regex(/^\d{10}$/, 'Account numbers have 10 digits.'),
});
export type PayoutAccountInput = z.input<typeof payoutAccountInput>;

async function resolve(data: z.output<typeof payoutAccountInput>): Promise<string> {
  try {
    return (await getPaystackClient().resolveAccount(data)).accountName;
  } catch (error) {
    if (error instanceof PaystackError) {
      throw new CoreError(
        'validation',
        'We could not find this account. Check the number and the bank.',
        'accountNumber',
      );
    }
    throw error;
  }
}

/** Looks up the account name so the owner can confirm it before saving. Owner only. */
export async function resolveBankAccount(
  actor: ActorContext,
  input: PayoutAccountInput,
): Promise<{ accountName: string }> {
  const data = payoutAccountInput.parse(input);
  await withTenant(actor.businessId, (tx) => requireMember(tx, actor, ['owner']));
  return { accountName: await resolve(data) };
}

/**
 * Moves an existing subaccount to the new bank account. If Paystack no longer knows the saved
 * subaccount (404: it was made with another key, e.g. test before live, or removed at Paystack),
 * a new one is created instead, so the seller is never stuck with an account they cannot change.
 */
async function updateOrRecreateSubaccount(
  code: string,
  details: { businessName: string; bankCode: string; accountNumber: string },
): Promise<string> {
  const paystack = getPaystackClient();
  try {
    return (await paystack.updateSubaccount(code, details)).subaccountCode;
  } catch (error) {
    if (error instanceof PaystackError && error.status === 404) {
      return (await paystack.createSubaccount(details)).subaccountCode;
    }
    throw error;
  }
}

/**
 * Saves where the business is paid: creates (or updates) its Paystack subaccount so payments
 * settle straight to the seller (docs/decisions/0001). Owner only.
 */
export async function savePayoutAccount(
  actor: ActorContext,
  input: PayoutAccountInput,
): Promise<PayoutSettings> {
  const data = payoutAccountInput.parse(input);
  const business = await withTenant(actor.businessId, async (tx) => {
    await requireMember(tx, actor, ['owner']);
    const [b] = await tx
      .select({ name: schema.businesses.name, code: schema.businesses.paystackSubaccountCode })
      .from(schema.businesses)
      .limit(1);
    return b!;
  });

  const accountName = await resolve(data);
  const bank = (await listBanks()).find((b) => b.code === data.bankCode);
  if (!bank) throw new CoreError('validation', 'Choose your bank from the list.', 'bankCode');

  const paystack = getPaystackClient();
  const details = {
    businessName: business.name,
    bankCode: data.bankCode,
    accountNumber: data.accountNumber,
  };
  let subaccountCode: string;
  try {
    subaccountCode = business.code
      ? await updateOrRecreateSubaccount(business.code, details)
      : (await paystack.createSubaccount(details)).subaccountCode;
  } catch (error) {
    if (error instanceof PaystackError) {
      throw new CoreError('conflict', `Paystack could not save this account: ${error.message}`);
    }
    throw error;
  }

  await withTenant(actor.businessId, (tx) =>
    tx
      .update(schema.businesses)
      .set({
        paystackSubaccountCode: subaccountCode,
        payoutBankCode: data.bankCode,
        payoutBankName: bank.name,
        payoutAccountName: accountName,
        payoutAccountLast4: data.accountNumber.slice(-4),
      })
      .where(eq(schema.businesses.id, actor.businessId)),
  );
  return {
    configured: true,
    bankName: bank.name,
    accountName,
    accountLast4: data.accountNumber.slice(-4),
  };
}

/**
 * Removes the business's bank account: no new online payments (links, store checkout, transfer
 * accounts) until one is added again. Owner only. The subaccount is left alone at Paystack, so
 * payments customers already started still settle to that account and never to Fulcra.
 */
export async function removePayoutAccount(actor: ActorContext): Promise<PayoutSettings> {
  await withTenant(actor.businessId, async (tx) => {
    await requireMember(tx, actor, ['owner']);
    await tx
      .update(schema.businesses)
      .set({
        paystackSubaccountCode: null,
        payoutBankCode: null,
        payoutBankName: null,
        payoutAccountName: null,
        payoutAccountLast4: null,
      })
      .where(eq(schema.businesses.id, actor.businessId));
  });
  return { configured: false, bankName: null, accountName: null, accountLast4: null };
}
