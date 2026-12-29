-- Personal sync accepts the new on-behalf purchase table.
alter table public.user_rows drop constraint if exists user_rows_tbl_check;
alter table public.user_rows add constraint user_rows_tbl_check check (tbl in (
  'records', 'categories', 'projects', 'project_payments',
  'loan_payments', 'money_accounts', 'on_behalf_purchases', 'trash'));
