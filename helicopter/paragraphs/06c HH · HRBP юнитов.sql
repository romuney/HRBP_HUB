-- ============================================================================
-- HH · HRBP юнитов → hrbp_hub_unit_hrbp. Справочный параграф: отчёт и выгрузку не меняет,
-- датасет таблицу не читает. Строка = юнит текущей структуры (is_current = 1).
--
--   прямой HRBP — тот, кто непосредственно HRBP юнита: его зона (hh_hrbp_zone, параграф 06 —
--                 корни с подъёмом, у всех HRBP, и у супер-HRBP тоже) начинается на самом глубоком
--                 узле пути юнита: на самом юните или на ближайшем предке. Корень на той же глубине у
--                 двоих — оба прямые. Ни одной зоны на пути — прямого нет (юнит видят только супер-HRBP).
--   допы HRBP   — все остальные HRBP отчёта, кто видит юнит по правилам доступа (hrbp_hub_access):
--                 HRBP с корнем зоны выше по ветке («зона выше») и супер-HRBP («супер-HRBP»).
--                 «руководитель» — доп в цепочке руководителей прямого HRBP на data_dt
--                 (is_head_flg из hrbp_hub_hrbp_viewers, параграф 06a). Админы отчёта — не HRBP,
--                 в допы не входят.
-- Колонки:
--   unit_id, unit_rk, unit_nm, lvl, path_nm, hc_now — юнит: id отчёта, ключ (mapped rk), имя, уровень,
--                     путь именами от компании, численность сейчас;
--   hrbp_n, hrbp_login, hrbp_nm, hrbp_list — прямые HRBP (несколько — через «, »; list — «ФИО (логин)»);
--   hrbp_root_nm     — где начинается зона прямого HRBP: «сам юнит» или имя предка;
--   add_n, add_login — допы HRBP: сколько и логины через «, » (ближние по ветке — первыми, супер-HRBP — в конце);
--   add_list         — допы словами: «ФИО (логин) — зона выше: <корень>, руководитель» / «… — супер-HRBP»;
--   add_logins       — логины допов массивом (порядок тот же);
--   all_logins       — все HRBP, кто видит юнит, массивом: прямые первыми, за ними допы.
-- ============================================================================
drop table if exists hrbp_hub_unit_hrbp;
create table hrbp_hub_unit_hrbp as
with cu as (                                 -- юниты текущей структуры
    select u.id, u.rk, u.nm, u.lvl, u.path, u.hc_now
    from hrbp_hub_unit u
    where u.is_current = 1
),
anc as (                                     -- юнит → узел его пути (сам юнит тоже) и глубина узла
    select x.unit_id, x.path[x.i] as anc_id, x.i as depth
    from (select cu.id as unit_id, cu.path, generate_series(1, array_length(cu.path, 1)) as i
          from cu) x
),
z as (                                       -- зоны всех HRBP, которые начинаются на пути юнита
    select n.unit_id, n.depth, z.hrbp_login as login, z.hrbp_nm, z.root_id
    from anc n
    join hh_hrbp_zone z on z.root_id = n.anc_id
),
d as (                                       -- прямые HRBP: зона на самом глубоком узле пути
    select z.unit_id, z.login, max(z.hrbp_nm) as hrbp_nm, max(z.root_id) as root_id, max(z.depth) as depth
    from z
    join (select unit_id, max(depth) as md from z group by unit_id) m
        on m.unit_id = z.unit_id and m.md = z.depth
    group by z.unit_id, z.login
),
a as (                                       -- кто видит юнит по доступу отчёта (без админов)
    select n.unit_id, a.login, max(a.hrbp_nm) as hrbp_nm,
           max(case when a.role = 'super' then 1 else 0 end) as is_super,
           max(case when a.role = 'hrbp' then n.depth end)  as depth,
           max(case when a.role = 'hrbp' then a.root_id end) as root_id
    from anc n
    join hrbp_hub_access a on a.root_id = n.anc_id
    where a.role in ('hrbp', 'super')
    group by n.unit_id, a.login
),
x as (                                       -- допы: видят юнит, но не прямые
    select a.unit_id, a.login, a.hrbp_nm, a.is_super, a.depth, a.root_id,
           max(coalesce(w.is_head_flg, 0)) as is_head
    from a
    left join d on d.unit_id = a.unit_id and d.login = a.login
    left join d dd on dd.unit_id = a.unit_id
    left join hrbp_hub_hrbp_viewers w on w.hrbp_login = dd.login and w.viewer_login = a.login
    where d.login is null
    group by a.unit_id, a.login, a.hrbp_nm, a.is_super, a.depth, a.root_id
),
dg as (
    select d.unit_id,
           count(*)                                                         as hrbp_n,
           string_agg(d.login, ', ' order by d.login)                       as hrbp_login,
           string_agg(coalesce(d.hrbp_nm, d.login), ', ' order by d.login)  as hrbp_nm,
           string_agg(coalesce(d.hrbp_nm, d.login) || ' (' || d.login || ')', ', '
               order by d.login)                                            as hrbp_list,
           max(d.root_id)                                                   as root_id
    from d
    group by d.unit_id
),
xg as (
    select x.unit_id,
           count(*) as add_n,
           string_agg(x.login, ', '
               order by x.is_super, x.depth desc, x.login)                  as add_login,
           string_agg(coalesce(x.hrbp_nm, x.login) || ' (' || x.login || ') — '
               || case when x.is_super = 1 and x.depth is null then 'супер-HRBP'
                       else 'зона выше: ' || coalesce(r.nm, x.root_id) end
               || case when x.is_head = 1 then ', руководитель' else '' end, '; '
               order by x.is_super, x.depth desc, x.login)                  as add_list,
           array_agg(x.login order by x.is_super, x.depth desc, x.login)   as add_logins
    from x
    left join hrbp_hub_unit r on r.id = x.root_id
    group by x.unit_id
),
al as (                                      -- все HRBP юнита: прямые, за ними допы
    select y.unit_id, array_agg(y.login order by y.ord, y.is_super, y.depth desc, y.login) as all_logins
    from (select d.unit_id, d.login, 0 as ord, 0 as is_super, 0 as depth from d
          union all
          select x.unit_id, x.login, 1, x.is_super, x.depth from x) y
    group by y.unit_id
),
pn as (                                      -- путь именами: компания / … / юнит
    select n.unit_id, string_agg(coalesce(u.nm, n.anc_id), ' / ' order by n.depth) as path_nm
    from anc n
    left join hrbp_hub_unit u on u.id = n.anc_id
    group by n.unit_id
)
select cu.id                                  as unit_id,
       cu.rk                                  as unit_rk,
       cu.nm                                  as unit_nm,
       cu.lvl,
       pn.path_nm,
       cu.hc_now,
       coalesce(dg.hrbp_n, 0)::int            as hrbp_n,
       dg.hrbp_login,
       dg.hrbp_nm,
       dg.hrbp_list,
       case when dg.root_id is null then null
            when dg.root_id = cu.id then 'сам юнит'
            else coalesce(r.nm, dg.root_id) end as hrbp_root_nm,
       coalesce(xg.add_n, 0)::int             as add_n,
       xg.add_login,
       xg.add_list,
       coalesce(xg.add_logins, '{}'::text[])  as add_logins,
       coalesce(al.all_logins, '{}'::text[])  as all_logins,
       p.data_dt
from cu
cross join hh_param p
left join pn on pn.unit_id = cu.id
left join dg on dg.unit_id = cu.id
left join hrbp_hub_unit r on r.id = dg.root_id
left join xg on xg.unit_id = cu.id
left join al on al.unit_id = cu.id
distributed by (unit_id);

-- Сводка в лабе usr_cross_data (как у «кто видит HRBP»; актуализирует параграф «Актуалайз лабы — HRBP юнитов»).
-- Владелец 27.11: только юнит, логин прямого HRBP и массивы логинов — допы отдельно, все HRBP юнита вместе.
drop table if exists usr_cross_data.hrbp_hub_unit_hrbp;
create table usr_cross_data.hrbp_hub_unit_hrbp as
select unit_nm      as management_unit_nm,
       unit_rk      as management_unit_rk,
       hrbp_login   as direct_hrbp_ad_login,
       add_logins   as add_hrbp_ad_logins,
       all_logins   as all_hrbp_ad_logins
from hrbp_hub_unit_hrbp
order by path_nm;
