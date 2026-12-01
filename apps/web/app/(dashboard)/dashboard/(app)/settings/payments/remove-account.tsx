'use client';

import { Button, FieldMessage } from '@fulcra/ui';
import { useRouter } from 'next/navigation';
import { useState, useTransition } from 'react';
import { removePayoutAction } from './actions';

/** Removes the saved bank account (asks once first). Owner only. */
export function RemoveAccount() {
  const router = useRouter();
  const [pending, startTransition] = useTransition();
  const [confirming, setConfirming] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const remove = () =>
    startTransition(async () => {
      setError(null);
      const result = await removePayoutAction();
      if (result.ok) {
        setConfirming(false);
        router.refresh();
      } else setError(result.message ?? 'Something went wrong.');
    });

  return (
    <div className="flex flex-col gap-2 border-t pt-3">
      {confirming ? (
        <>
          <p className="text-sm text-muted-foreground">
            Customers won&apos;t be able to pay you online (payment links, store checkout and
            transfer accounts) until you add an account again. Payments customers have already
            started still go to this account.
          </p>
          <div className="flex flex-wrap gap-2">
            <Button type="button" size="sm" variant="danger" onClick={remove} loading={pending}>
              Yes, remove it
            </Button>
            <Button type="button" size="sm" variant="ghost" onClick={() => setConfirming(false)}>
              Keep it
            </Button>
          </div>
        </>
      ) : (
        <div>
          <Button type="button" size="sm" variant="ghost" onClick={() => setConfirming(true)}>
            Remove this account
          </Button>
        </div>
      )}
      {error && <FieldMessage>{error}</FieldMessage>}
    </div>
  );
}
