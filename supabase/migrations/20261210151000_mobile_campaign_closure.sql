alter table public.mobile_campaigns
  add column closure_reason text
  check (closure_reason is null or char_length(btrim(closure_reason)) between 1 and 500);

create function public.mobile_close_campaign(p_campaign uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := auth.uid();
  v_campaign public.mobile_campaigns%rowtype;
  v_reason text := btrim(coalesce(p_reason, ''));
begin
  select * into v_campaign from public.mobile_campaigns
    where id = p_campaign and owner_id = v_user for update;
  if not found then raise exception 'Kampanye tidak ditemukan atau bukan milik Anda.'; end if;
  if v_campaign.status <> 'active' then
    raise exception 'Kampanye sudah tidak aktif.';
  end if;
  if exists (select from public.mobile_donations where campaign_id = p_campaign) then
    raise exception 'Kampanye tidak dapat diakhiri karena sudah ada donatur.';
  end if;
  if char_length(v_reason) not between 1 and 500 then
    raise exception 'Isi alasan penutupan (1–500 karakter).';
  end if;
  update public.mobile_campaigns set status = 'ended', closure_reason = v_reason
    where id = p_campaign;
  return jsonb_build_object('id', p_campaign, 'status', 'ended', 'closure_reason', v_reason);
end $$;

revoke all on function public.mobile_close_campaign(uuid, text) from public, anon, authenticated;
grant execute on function public.mobile_close_campaign(uuid, text) to authenticated;

-- Clients using the previous endpoint must update to supply a closure reason.
revoke execute on function public.mobile_end_campaign(uuid) from public, anon, authenticated;

create policy mobile_proof_requires_donation on public.mobile_proofs
  as restrictive for insert to authenticated
  with check (exists (
    select from public.mobile_donations d where d.campaign_id = mobile_proofs.campaign_id
  ));

create policy mobile_proof_storage_requires_donation on storage.objects
  as restrictive for insert to authenticated
  with check (bucket_id <> 'mobile-proofs' or exists (
    select from public.mobile_donations d
    where d.campaign_id::text = split_part(name, '/', 1)
  ));
