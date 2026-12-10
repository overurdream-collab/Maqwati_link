import { AsyncLocalStorage } from 'node:async_hooks';
export const actorContext = new AsyncLocalStorage();
export function operationReadScope() {
  const context = actorContext.getStore(),
    permissions = context?.staff?.permissions;
  if (
    !permissions ||
    permissions.some((p) => ['operations.read', 'statements.read'].includes(p))
  )
    return { actor: null, own: true, pending: false };
  return {
    actor: context.principalId,
    own: permissions.includes('operations.own.read'),
    pending: permissions.includes('pending.read'),
  };
}
