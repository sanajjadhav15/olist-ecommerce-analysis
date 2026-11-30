/*
Q3: Top 3 sellers in each state
Question: Which sellers bring the most seller sales in each seller state?

Definitions:
  - revenue = sum of order_items.price (freight excluded), same as Q1 and Q2.
  - state = sellers.seller_state (where the seller is based, not where the customer is).
  - orders = count of DISTINCT order_id (one order can have several item rows).
Statuses excluded: canceled, unavailable (same as Q2).
Dates: all dates are used (ranking question, same as Q2).
Ranking: RANK() over revenue descending within each seller_state. Tied sellers share a rank,
  so a tie at rank 3 would return more than 3 rows for that state.
  RANK was chosen over ROW_NUMBER (which cuts ties arbitrarily) and DENSE_RANK
  (which returns extra rows after a tie), because it stays closest to "top 3" while treating ties fairly.
Minimum orders: none. Revenue decides the rank, and the order count is shown for context.

Assumptions / notes:
  - sellers.seller_id was checked to be unique (3,095 rows and 3,095 distinct), so the join is many-to-one.
  - WHERE runs before window functions are calculated, so the rank is computed in a CTE
    and filtered in the outer query.
  - States with fewer than 3 sellers return fewer rows.
*/


-- Step 1: revenue and order count per seller
-- Tests: seller sales per seller, with the seller's state.
-- Found: 3,053 sellers appear. The other 42 of 3,095 have no orders, or only canceled/unavailable ones.
select s.seller_id,
       s.seller_state,
       round(sum(oi.price)::numeric, 2) as revenue,
       count(distinct oi.order_id) as orders
from sellers s
join order_items oi on s.seller_id = oi.seller_id
join orders o on o.order_id = oi.order_id
where o.order_status not in ('unavailable', 'canceled')
group by s.seller_id, s.seller_state
order by revenue desc;


-- Step 2 and 3: rank sellers within each state and keep the top 3
-- Tests: the three highest-revenue sellers per seller_state.
-- Found: 57 rows across 23 states. No state has more than 3 rows, so no tie at rank 3.
--        Fewer than 69 rows (23 x 3) because some states have fewer than 3 sellers with sales.
--        Some top sellers have very high order volume, others only a few orders (see the orders column).
with seller_revenue as (
    select s.seller_id,
           s.seller_state,
           round(sum(oi.price)::numeric, 2) as revenue,
           count(distinct oi.order_id) as orders
    from sellers s
    join order_items oi on s.seller_id = oi.seller_id
    join orders o on o.order_id = oi.order_id
    where o.order_status not in ('unavailable', 'canceled')
    group by s.seller_id, s.seller_state
),
ranked as (
    select seller_id,
           seller_state,
           revenue,
           orders,
           rank() over (partition by seller_state order by revenue desc) as rnk
    from seller_revenue
)
select seller_id, seller_state, revenue, orders, rnk
from ranked
where rnk <= 3
order by seller_state, rnk, revenue desc;


-- Check A: total of seller revenue equals a direct SUM with the same filters
-- Found: both are 13,494,400.74.
select (select round(sum(oi.price)::numeric, 2)
        from order_items oi
        join orders o on o.order_id = oi.order_id
        where o.order_status not in ('unavailable', 'canceled')) as direct_total;


-- Check B: states that return fewer than 3 rows
-- Tests: that the 12 missing rows (69 - 57) are explained by states with fewer than 3 sellers.
-- Found: 12
with seller_revenue as (
    select s.seller_id, s.seller_state,
           round(sum(oi.price)::numeric, 2) as revenue
    from sellers s
    join order_items oi on s.seller_id = oi.seller_id
    join orders o on o.order_id = oi.order_id
    where o.order_status not in ('unavailable', 'canceled')
    group by s.seller_id, s.seller_state
)
select seller_state, count(*) as sellers
from seller_revenue
group by seller_state
having count(*) < 3
order by sellers;


-- Check C: ties inside the top 3
-- Tests: whether any state has two sellers sharing a rank within the top 3.
-- Found: no rows returned means no ties.
with seller_revenue as (
    select s.seller_id, s.seller_state,
           round(sum(oi.price)::numeric, 2) as revenue
    from sellers s
    join order_items oi on s.seller_id = oi.seller_id
    join orders o on o.order_id = oi.order_id
    where o.order_status not in ('unavailable', 'canceled')
    group by s.seller_id, s.seller_state
),
ranked as (
    select seller_state, revenue,
           rank() over (partition by seller_state order by revenue desc) as rnk
    from seller_revenue
)
select seller_state
from ranked
where rnk <= 3
group by seller_state
having count(*) > count(distinct rnk);


/*
Checks:
  - Seller revenue reconciles with the direct SUM(price): 13,494,400.74 (Check A).
  - 3,053 sellers in the result, 42 of 3,095 have no sales after the filter.
  - Rank restarts at 1 in each state (partition by), checked on SP.
  - 57 rows across 23 states, shortfall explained by small states (Check B).
  - No ties inside the top 3 (Check C).

Limitations:
  - Some top-3 sellers have few orders, so a high rank can rest on a handful of sales.
  - Ranking is by seller_state, so sellers are compared only with sellers in their own state.
  - Revenue excludes freight and Olist's fee.
*/