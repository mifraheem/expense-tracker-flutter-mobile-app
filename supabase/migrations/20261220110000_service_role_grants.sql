-- This project does not grant table access to service_role by default. The
-- email-inbound function (service role) must read inboxes and write drafts.
grant select on public.inboxes to service_role;
grant select, insert, update on public.email_drafts to service_role;
