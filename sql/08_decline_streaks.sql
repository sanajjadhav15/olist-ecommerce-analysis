/*
Q8: Three-month decline streaks
Question: Which categories had monthly revenue fall three months in a row, and when did each streak end?

Definitions:
  - revenue = sum of order_items.price, by category and month of purchase (same as Q1 and Q2).
  - category = COALESCE(English name, Portuguese name, 'Uncategorised') (DECISIONS.md entry 9).
  - fall = strictly lower than the previous month.
  - streak = m1 > m2 > m3 > m4 (each month lower than the one right before it). The ending month is m4.
  - one row per ending month, so a 5-month fall gives two rows.
Statuses excluded: canceled, unavailable (same as Q1 and Q2).
Months: Jan 2017 to Aug 2018 (20 contiguous months, same as Q1). Sep to Dec 2016 and
  Sep to Oct 2018 are thin or partial, so a drop into or out of them would be a data artifact.
Minimum size: categories with at least R$100,000 total revenue over the 20 months
  (27 of 74 categories). Below that, about R$5,000 a month, three falls in a row can be noise.

Assumptions / notes:
  - Every category gets a row for every month (zero-filled), so LAG always compares with the real previous month.
  - A drop to zero counts as a fall. A move from 0 to 0 is not a fall (not strictly lower).
  - Uncategorised is a catch-all bucket, so its trend is hard to interpret.
  - A window function cannot be filtered where it is computed, so LAG is in one CTE and the streak filter in the next.
  - The month list is cast to timestamp so it matches date_trunc on the order timestamps.
*/


-- Step 1a: monthly revenue per category
-- Tests: revenue for each category and month that has sales.
-- Found: 1,246 rows. Fewer than 74 x 20 = 1,480, because months with no sales
--        have no row yet. Step 2 builds the full grid.
select coalesce(ct.product_category_name_english, p.product_category_name, 'Uncategorised') as category,
       date_trunc('month', o.order_purchase_timestamp) as month,
       round(sum(oi.price)::numeric, 2) as revenue
from orders o
join order_items oi on o.order_id = oi.order_id
left join products p on oi.product_id = p.product_id
left join category_translation ct on ct.product_category_name = p.product_category_name
where o.order_purchase_timestamp >= '2017-01-01'
  and o.order_purchase_timestamp <  '2018-09-01'
  and o.order_status not in ('canceled', 'unavailable')
group by 1, 2
order by category, month;


-- Step 1b: total revenue per category and threshold counts
-- Tests: how many categories are big enough to analyse.
-- Found: 74 categories in total. At least R$100,000: 27. At least R$50,000: 35. At least R$20,000: 49.
--        Largest: health_beauty (R$1,251,145.54). Smallest: security_and_services (R$283.29).
with category_revenue as (
    select coalesce(ct.product_category_name_english, p.product_category_name, 'Uncategorised') as category,
           round(sum(oi.price)::numeric, 2) as revenue
    from orders o
    join order_items oi on o.order_id = oi.order_id
    left join products p on oi.product_id = p.product_id
    left join category_translation ct on ct.product_category_name = p.product_category_name
    where o.order_purchase_timestamp >= '2017-01-01'
      and o.order_purchase_timestamp <  '2018-09-01'
      and o.order_status not in ('canceled', 'unavailable')
    group by category
)
select category,
       revenue,
       count(*) over () as total_categories,
       count(*) filter (where revenue >= 100000) over () as categories_100k,
       count(*) filter (where revenue >= 50000) over () as categories_50k,
       count(*) filter (where revenue >= 20000) over () as categories_20k
from category_revenue
order by revenue desc;


-- Check 1: category-month revenue reconciles with the direct total
-- Tests: that grouping by category and month loses or double counts nothing.
-- Found: both totals are 13,449,529.68.
with category_month as (
    select date_trunc('month', o.order_purchase_timestamp) as month,
           coalesce(ct.product_category_name_english, p.product_category_name, 'Uncategorised') as category,
           round(sum(oi.price)::numeric, 2) as revenue
    from orders o
    join order_items oi on o.order_id = oi.order_id
    left join products p on oi.product_id = p.product_id
    left join category_translation ct on ct.product_category_name = p.product_category_name
    where o.order_purchase_timestamp >= '2017-01-01'
      and o.order_purchase_timestamp <  '2018-09-01'
      and o.order_status not in ('canceled', 'unavailable')
    group by 1, 2
)
select (select sum(revenue) from category_month) as sum_of_category_months,
       (select round(sum(oi.price)::numeric, 2)
        from orders o
        join order_items oi on o.order_id = oi.order_id
        where o.order_purchase_timestamp >= '2017-01-01'
          and o.order_purchase_timestamp <  '2018-09-01'
          and o.order_status not in ('canceled', 'unavailable')) as direct_total;


-- Step 2: full category x month grid, zero-filled
-- Tests: that every eligible category has exactly one row for every month.
-- Found: 540 rows = 27 categories x 20 months (Jan 2017 to Aug 2018).
--        8 cells are zero-filled (see the zero-filled check below).
with monthly_revenue as (
    select coalesce(ct.product_category_name_english, p.product_category_name, 'Uncategorised') as category,
           date_trunc('month', o.order_purchase_timestamp) as month,
           round(sum(oi.price)::numeric, 2) as revenue
    from orders o
    join order_items oi on o.order_id = oi.order_id
    left join products p on oi.product_id = p.product_id
    left join category_translation ct on ct.product_category_name = p.product_category_name
    where o.order_purchase_timestamp >= '2017-01-01'
      and o.order_purchase_timestamp <  '2018-09-01'
      and o.order_status not in ('canceled', 'unavailable')
    group by category, month
),
eligible_categories as (
    select category
    from monthly_revenue
    group by category
    having sum(revenue) >= 100000
),
months as (
    select generate_series('2017-01-01'::date, '2018-08-01'::date, interval '1 month')::timestamp as month
),
full_grid as (
    select ec.category,
           m.month,
           coalesce(mr.revenue, 0) as revenue
    from eligible_categories ec
    cross join months m
    left join monthly_revenue mr
           on mr.category = ec.category
          and mr.month = m.month
)
select category, month, revenue
from full_grid
order by category, month;


-- Step 2 check: which cells were zero-filled
-- Tests: which of the 540 category-months had no sales.
-- Found: 8 cells. computers: Mar, Apr, May, Jun, Jul 2017 and Feb, Mar 2018 (7 cells).
--        construction_tools_construction: Apr 2017 (1 cell).
--        Zeros can only end a streak (0 to 0 is not a fall). computers has lumpy sales,
--        so any streak ending on its Feb 2018 zero is a decline into a month with no sales.
with monthly_revenue as (
    select coalesce(ct.product_category_name_english, p.product_category_name, 'Uncategorised') as category,
           date_trunc('month', o.order_purchase_timestamp) as month,
           round(sum(oi.price)::numeric, 2) as revenue
    from orders o
    join order_items oi on o.order_id = oi.order_id
    left join products p on oi.product_id = p.product_id
    left join category_translation ct on ct.product_category_name = p.product_category_name
    where o.order_purchase_timestamp >= '2017-01-01'
      and o.order_purchase_timestamp <  '2018-09-01'
      and o.order_status not in ('canceled', 'unavailable')
    group by category, month
),
eligible_categories as (
    select category
    from monthly_revenue
    group by category
    having sum(revenue) >= 100000
),
months as (
    select generate_series('2017-01-01'::date, '2018-08-01'::date, interval '1 month')::timestamp as month
),
full_grid as (
    select ec.category,
           m.month,
           coalesce(mr.revenue, 0) as revenue
    from eligible_categories ec
    cross join months m
    left join monthly_revenue mr
           on mr.category = ec.category
          and mr.month = m.month
)
select category, month
from full_grid
where revenue = 0
order by category, month;


-- Step 3: add the three previous months for each category
-- Tests: that LAG looks back within each category, never across categories.
-- Found: 540 rows. The first month of each category has NULL in all three lags
--        (27 NULLs in lag 1, 54 in lag 2, 81 in lag 3), as expected for 27 categories.
with monthly_revenue as (
    select coalesce(ct.product_category_name_english, p.product_category_name, 'Uncategorised') as category,
           date_trunc('month', o.order_purchase_timestamp) as month,
           round(sum(oi.price)::numeric, 2) as revenue
    from orders o
    join order_items oi on o.order_id = oi.order_id
    left join products p on oi.product_id = p.product_id
    left join category_translation ct on ct.product_category_name = p.product_category_name
    where o.order_purchase_timestamp >= '2017-01-01'
      and o.order_purchase_timestamp <  '2018-09-01'
      and o.order_status not in ('canceled', 'unavailable')
    group by category, month
),
eligible_categories as (
    select category
    from monthly_revenue
    group by category
    having sum(revenue) >= 100000
),
months as (
    select generate_series('2017-01-01'::date, '2018-08-01'::date, interval '1 month')::timestamp as month
),
full_grid as (
    select ec.category,
           m.month,
           coalesce(mr.revenue, 0) as revenue
    from eligible_categories ec
    cross join months m
    left join monthly_revenue mr
           on mr.category = ec.category
          and mr.month = m.month
),
with_lags as (
    select category,
           month,
           revenue,
           lag(revenue, 1) over (partition by category order by month) as revenue_lag_1,
           lag(revenue, 2) over (partition by category order by month) as revenue_lag_2,
           lag(revenue, 3) over (partition by category order by month) as revenue_lag_3
    from full_grid
)
select category, month, revenue, revenue_lag_1, revenue_lag_2, revenue_lag_3
from with_lags
order by category, month;


-- Step 4: categories with three falls in a row, and the month each streak ended
-- Tests: m1 > m2 > m3 > m4, each month strictly lower than the one right before it, within each category.
-- Found: 19 streak rows across 12 of the 27 categories. No streak ends on a zero cell.
--        14 of the 19 end between Apr and Aug 2018.
--        computers_accessories has 4 overlapping rows (May to Aug 2018) from one six-fall run,
--        and baby has 2 rows (Jul and Aug 2018).
--        toys and garden_tools end in Feb 2018 after the Nov 2017 peak, so those are post-peak falls.
--        The first three months of each category drop out automatically, because a comparison with NULL is never true.
with monthly_revenue as (
    select coalesce(ct.product_category_name_english, p.product_category_name, 'Uncategorised') as category,
           date_trunc('month', o.order_purchase_timestamp) as month,
           round(sum(oi.price)::numeric, 2) as revenue
    from orders o
    join order_items oi on o.order_id = oi.order_id
    left join products p on oi.product_id = p.product_id
    left join category_translation ct on ct.product_category_name = p.product_category_name
    where o.order_purchase_timestamp >= '2017-01-01'
      and o.order_purchase_timestamp <  '2018-09-01'
      and o.order_status not in ('canceled', 'unavailable')
    group by category, month
),
eligible_categories as (
    select category
    from monthly_revenue
    group by category
    having sum(revenue) >= 100000
),
months as (
    select generate_series('2017-01-01'::date, '2018-08-01'::date, interval '1 month')::timestamp as month
),
full_grid as (
    select ec.category,
           m.month,
           coalesce(mr.revenue, 0) as revenue
    from eligible_categories ec
    cross join months m
    left join monthly_revenue mr
           on mr.category = ec.category
          and mr.month = m.month
),
with_lags as (
    select category,
           month,
           revenue,
           lag(revenue, 1) over (partition by category order by month) as revenue_lag_1,
           lag(revenue, 2) over (partition by category order by month) as revenue_lag_2,
           lag(revenue, 3) over (partition by category order by month) as revenue_lag_3
    from full_grid
),
decline_streaks as (
    select category,
           month,
           revenue,
           revenue_lag_1,
           revenue_lag_2,
           revenue_lag_3
    from with_lags
    where revenue < revenue_lag_1
      and revenue_lag_1 < revenue_lag_2
      and revenue_lag_2 < revenue_lag_3
)
select category,
       month as ending_month,
       revenue_lag_3 as m1_revenue,
       revenue_lag_2 as m2_revenue,
       revenue_lag_1 as m3_revenue,
       revenue as m4_revenue
from decline_streaks
order by category, month;

/*
Checks:
  - Category-month revenue reconciles with the direct total: 13,449,529.68 on both sides.
  - Grid is 27 categories x 20 months = 540 rows, with 8 zero-filled cells.
  - LAG NULL counts are 27, 54 and 81, as expected.
  - One streak row hand-checked: each month is lower than the previous one.

Limitations:
  - One row per ending month, so long falls appear several times. Count distinct categories (12), not rows (19).
  - The R$100,000 threshold keeps 27 of 74 categories, so smaller categories are not analysed.
  - Three falls can reflect seasonality (the Nov 2017 peak) and not a lasting decline.
  - Only 20 months of data, so a category cannot be compared with the same season a year earlier.
*/