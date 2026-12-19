-- Row level security and administrator checks. Run in the Supabase SQL editor (or execute_sql).
-- Everything is rolled back: the block always ends by raising an exception that lists the results.
-- Needs the admin code to be set (private.admin_secret); replace ADMIN_CODE below with it when running.
do $$
declare
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid();
  pa uuid := gen_random_uuid(); pb uuid := gen_random_uuid();
  ok boolean; cnt int; msgs text := '';
begin
  insert into auth.users (id, email, instance_id, aud, role) values
    (a, 'a@test.invalid', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
    (b, 'b@test.invalid', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  set local role authenticated;
  insert into public.profiles (id, owner, display_name) values (pa, a, 'Alice');
  perform public.sync_push(jsonb_build_array(jsonb_build_object('profile_id', pa, 'kind', 'vocabulary', 'record_id', 'x', 'payload', '{"w":"hello"}'::jsonb, 'updated_at', now())));
  select count(*) into cnt from public.learner_records; msgs := msgs || 'A sees own records: ' || cnt || '; ';
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  set local role authenticated;
  insert into public.profiles (id, owner, display_name) values (pb, b, 'Bob');
  select count(*) into cnt from public.learner_records; msgs := msgs || 'B sees records (expect 0): ' || cnt || '; ';
  begin
    perform public.sync_push(jsonb_build_array(jsonb_build_object('profile_id', pa, 'kind', 'vocabulary', 'record_id', 'evil', 'payload', '{}'::jsonb, 'updated_at', now())));
    msgs := msgs || 'B WROTE INTO A (BAD); ';
  exception when others then msgs := msgs || 'B blocked writing into A: ok; '; end;
  begin perform public.admin_overview(); msgs := msgs || 'non-admin ran admin_overview (BAD); ';
  exception when others then msgs := msgs || 'non-admin blocked: ok; '; end;
  select public.claim_admin('0000') into ok; msgs := msgs || 'wrong code -> ' || ok || '; ';
  select public.claim_admin('ADMIN_CODE') into ok; msgs := msgs || 'right code -> ' || ok || '; ';
  select count(*) into cnt from public.admin_list_profiles(); msgs := msgs || 'admin list (expect all): ' || cnt || '; ';
  begin perform public.admin_set_setting('ai_base_url', 'http://bad'); msgs := msgs || 'http accepted (BAD); ';
  exception when others then msgs := msgs || 'http rejected: ok; '; end;
  perform public.admin_delete_profile(pa);
  reset role;
  select count(*) into cnt from public.learner_records where profile_id = pa; msgs := msgs || 'records after admin delete (expect 0): ' || cnt || '; ';
  set local role anon;
  select count(*) into cnt from public.profiles; msgs := msgs || 'anon sees profiles (expect 0): ' || cnt || '; ';
  begin perform public.is_admin(); msgs := msgs || 'anon ran is_admin (BAD); '; exception when others then msgs := msgs || 'anon blocked: ok; '; end;
  reset role;
  raise exception 'RESULTS: %', msgs;
end $$;
