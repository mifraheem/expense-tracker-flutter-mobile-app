-- The group migrations relied on Supabase's default table grants, which this
-- project does not have, so every group read failed with 403 (42501). RLS
-- policies decide which rows; these grants only let the policies apply.
-- Writes to the group tables still go through the RPCs only.
grant select on public.groups, public.group_members, public.group_expenses,
  public.expense_shares, public.settlements to authenticated;
grant select, insert, update, delete on public.profiles to authenticated;
