import { ApiError } from '../validation.mjs';
export const ADMIN_ROLES = {
  system_admin: ['*'],
  package_manager: [
    'catalog.read',
    'catalog.write',
    'billing.read',
    'billing.review',
    'billing.policy',
    'subscriptions.read',
  ],
  finance_verifier: [
    'catalog.read',
    'billing.read',
    'billing.review',
    'billing.verify',
    'billing.activate',
  ],
  staff_manager: ['staff.admin.read', 'staff.admin.write'],
  survey_manager: [
    'engagement.read',
    'surveys.read',
    'surveys.manage',
    'surveys.results',
  ],
  customer_support: ['engagement.read', 'feedback.read', 'feedback.manage'],
};
export function requireAdminPermission(session, method, path) {
  if (path === '/admin/api/session' || path === '/admin/api/logout') return;
  if (session.permissions?.includes('*')) return;
  let permission;
  if (path === '/admin/api/home-banners')
    permission = method === 'GET' ? 'home_banners.read' : 'home_banners.publish';
  else if (path.startsWith('/admin/api/engagement/')) {
    if (
      path.includes('/tickets') ||
      path.includes('/attachments') ||
      path.endsWith('/assignees')
    )
      permission = method === 'GET' ? 'feedback.read' : 'feedback.manage';
    else if (
      path.includes('/results') ||
      path.includes('/export') ||
      path.includes('/responses/')
    )
      permission = 'surveys.results';
    else if (path.includes('/surveys') || path.endsWith('/audience-count'))
      permission = method === 'GET' ? 'surveys.read' : 'surveys.manage';
    else
      permission =
        method === 'GET' ? 'engagement.read' : 'engagement.configure';
  } else if (path.startsWith('/admin/api/staff'))
    permission = method === 'GET' ? 'staff.admin.read' : 'staff.admin.write';
  else if (path.startsWith('/admin/api/billing/')) {
    permission =
      method === 'GET'
        ? 'billing.read'
        : path.endsWith('/verify-deposit')
          ? 'billing.verify'
          : path.endsWith('/approve')
            ? 'billing.activate'
            : path.endsWith('/review')
              ? 'billing.review'
              : path.endsWith('/policy') || path.endsWith('/trials')
                ? 'billing.policy'
                : 'billing.accounts';
  } else if (/^\/admin\/api\/plans(?:\/|$)/.test(path))
    permission = method === 'GET' ? 'catalog.read' : 'catalog.write';
  else if (path.startsWith('/admin/api/subscriptions') && method === 'GET')
    permission = 'subscriptions.read';
  if (!permission || !session.permissions?.includes(permission))
    throw new ApiError(
      403,
      'admin_permission',
      'لا تملك الصلاحية الإدارية المطلوبة.',
    );
}
