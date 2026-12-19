-- Owners may edit farm profile details, but only platform administrators may
-- change tenant lifecycle state or tenant identity fields.
begin;

revoke update on public.farms from authenticated;
grant update(name,location,contact_email,contact_phone,logo_path)
on public.farms to authenticated;

commit;
