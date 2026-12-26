-- V109 · Page: foto, testo e collegamenti propri, come nella pagina pubblica dei concorrenti.
-- bio nulla = si mostra quella scritta su Discogs. social: {"instagram": "nome", ...}. link: al massimo 5 indirizzi.

create schema if not exists interno;
revoke all on schema interno from public, anon;
grant usage on schema interno to authenticated;

alter table public.pagine
  add column if not exists bio text,
  add column if not exists social jsonb not null default '{}'::jsonb,
  add column if not exists link text[] not null default '{}',
  add column if not exists foto text;

alter table public.pagine
  add constraint pagine_bio_check check (bio is null or char_length(bio) <= 160),
  add constraint pagine_social_check check (jsonb_typeof(social) = 'object' and octet_length(social::text) <= 600),
  add constraint pagine_link_check check (cardinality(link) <= 5 and octet_length(array_to_string(link, ' ')) <= 1200),
  add constraint pagine_foto_check check (foto is null or foto like id::text || '/%');

-- le stesse parole coperte in Chat
create or replace function public.pagine_pulisci() returns trigger language plpgsql set search_path = '' as $$
begin
  if new.bio is not null then
    new.bio := regexp_replace(new.bio,
      '\m(stronz[oaie]|cazz[oi]|vaffanculo|coglion[ei]|merd[ae]|idiot[ai]|puttan[ae]|bastard[oi]|fuck|shit|bitch|asshole)\M',
      '•••', 'gi');
  end if;
  new.aggiornato := now();
  return new;
end $$;
revoke all on function public.pagine_pulisci() from public, anon, authenticated;
drop trigger if exists pagine_pulisci on public.pagine;
create trigger pagine_pulisci before insert or update on public.pagine for each row execute function public.pagine_pulisci();

-- La Page di «chi» è visibile a chi sta guardando? (la mia, oppure pubblica e senza blocco)
create or replace function interno.pagina_visibile(chi text) returns boolean
language sql stable security definer set search_path = '' as $$
  select (select auth.uid()) is not null and (
    chi = (select auth.uid())::text
    or exists (select 1 from public.pagine g where g.id::text = chi and g.pubblico
               and not exists (select 1 from public.chat_blocchi b where b.chi = g.id and b.bloccato = (select auth.uid())))
  )
$$;
revoke all on function interno.pagina_visibile(text) from public, anon;
grant execute on function interno.pagina_visibile(text) to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('pagina-foto', 'pagina-foto', false, 1048576, array['image/jpeg'])
on conflict (id) do nothing;

drop policy if exists "pagina foto: carico la mia" on storage.objects;
create policy "pagina foto: carico la mia" on storage.objects for insert to authenticated
with check (bucket_id = 'pagina-foto' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists "pagina foto: tolgo la mia" on storage.objects;
create policy "pagina foto: tolgo la mia" on storage.objects for delete to authenticated
using (bucket_id = 'pagina-foto' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists "pagina foto: la vede chi vede la pagina" on storage.objects;
create policy "pagina foto: la vede chi vede la pagina" on storage.objects for select to authenticated
using (bucket_id = 'pagina-foto' and interno.pagina_visibile((storage.foldername(name))[1]));

drop function if exists public.pagina_di(uuid);
create function public.pagina_di(chi uuid)
returns table(id uuid, discogs text, nome text, pubblico boolean, muro bigint[], tutti boolean, wantlist boolean, liste jsonb,
              bio text, social jsonb, link text[], foto text)
language sql stable security definer set search_path = '' as $$
  select p.id, p.discogs_username, public.chat_nome_di(p), g.pubblico, g.muro, g.tutti, g.wantlist, g.liste,
         g.bio, g.social, g.link, g.foto
  from public.profiles p
  join public.pagine g on g.id = p.id
  where p.id = chi
    and p.discogs_username is not null
    and interno.pagina_visibile(p.id::text)
$$;
revoke all on function public.pagina_di(uuid) from public, anon;
grant execute on function public.pagina_di(uuid) to authenticated;
