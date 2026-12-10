create or replace function public.mobile_donate_once(
  p_request uuid, p_campaign uuid, p_amount bigint
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := auth.uid();
  v_donation public.mobile_donations%rowtype;
begin
  if v_user is null or p_request is null or coalesce(p_amount, 0) < 5000 then
    raise exception 'Donasi minimum Rp5.000';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_request::text, 0)
  );
  select * into v_donation from public.mobile_donations where id = p_request;
  if found then
    if v_donation.donor_id is distinct from v_user
      or v_donation.campaign_id is distinct from p_campaign
      or v_donation.amount is distinct from p_amount then
      raise exception 'Referensi donasi tidak cocok';
    end if;
  else
    update public.mobile_campaigns set collected = collected + p_amount
      where id = p_campaign and owner_id is distinct from v_user
        and status = 'active' and collected < target;
    if not found then raise exception 'Campaign tidak dapat menerima donasi'; end if;
    update public.mobile_profiles set balance = balance - p_amount
      where id = v_user and balance >= p_amount;
    if not found then raise exception 'Saldo tidak cukup'; end if;
    insert into public.mobile_donations(id, campaign_id, donor_id, amount)
      values (p_request, p_campaign, v_user, p_amount)
      returning * into v_donation;
  end if;
  return jsonb_build_object('id', v_donation.id, 'amount', v_donation.amount,
    'created_at', v_donation.created_at);
end $$;

revoke all on function public.mobile_donate_once(uuid, uuid, bigint) from public, anon, authenticated;
grant execute on function public.mobile_donate_once(uuid, uuid, bigint) to authenticated;
