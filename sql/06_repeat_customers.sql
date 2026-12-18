/*
Q6: Repeat customers
Question: How many customers placed 1, 2, or 3+ orders, and what share came back?

Definitions:
  - person = customers.customer_unique_id (DECISIONS.md entry 2). customer_id is only the join key.
  - orders counted: all orders, any status. The question is about coming back, not revenue.
  - buckets: 1 order, 2 orders, 3+ orders.
  - % repeat = people with 2 or more orders / all distinct people * 100.
Dates: all dates are used.

Assumptions / notes:
  - orders has one row per order, so counting DISTINCT order_id is the same as counting rows here,
    and stays safe if a join is added later.
  - customer_id is unique per order, so the join from orders to customers cannot multiply rows.
  - A low repeat rate is a finding, not a bug. 99,441 orders belong to 96,096 people, so at most
    3,345 people can be repeat customers (about 3.5%).
Limitations:
  - A person with a canceled order plus one real order counts as a repeat customer.
*/


-- Step 1: one row per person with their order count
-- Tests: that grouping by customer_unique_id gives one row per person.
-- Found: 96,096 rows (one per distinct customer_unique_id), order counts sum to 99,441,
--        maximum 17 orders for one person.
with order_counts as (
    select c.customer_unique_id,
           count(distinct o.order_id) as order_count
    from orders o
    join customers c on c.customer_id = o.customer_id
    group by c.customer_unique_id
)
select customer_unique_id, order_count
from order_counts
order by order_count desc;


-- Check 1: the person with 17 orders
-- Tests: whether the maximum is a data error or a real repeat buyer.
-- Found: the 17 orders are spread over different days across the years, not clustered,
--        so this looks like a genuine repeat buyer. Statuses: shipped, delivered, unavailable.
--        The person is kept in the data (one row in the 3+ bucket).
select c.customer_unique_id,
       o.order_id,
       o.order_status,
       o.order_purchase_timestamp
from orders o
join customers c on c.customer_id = o.customer_id
where c.customer_unique_id = (
    select c2.customer_unique_id
    from orders o2
    join customers c2 on c2.customer_id = o2.customer_id
    group by c2.customer_unique_id
    order by count(distinct o2.order_id) desc
    limit 1
)
order by o.order_purchase_timestamp;


-- Check 2: the tail of the distribution
-- Tests: whether 17 orders is an isolated case or the end of a gradual tail.
-- Found: 17 orders: 1 person, 9 orders: 1 person, 7 orders: 3 people, 6 orders: 6 people,
--        5 orders: 8 people. The tail is thin, and 17 stands well apart from the next value 9.
with order_counts as (
    select c.customer_unique_id,
           count(distinct o.order_id) as order_count
    from orders o
    join customers c on c.customer_id = o.customer_id
    group by c.customer_unique_id
)
select order_count, count(*) as people
from order_counts
where order_count >= 5
group by order_count
order by order_count desc;

-- Step 2: people per order-count bucket
-- Tests: how many customers placed 1, 2, or 3+ orders.
-- Found: 1 order: 93,099 people. 2 orders: 2,745. 3+ orders: 252.
--        These sum to 96,096 (all distinct people).
--        People with 2+ orders: 2,997, below the upper bound of 3,345.
--        The 3+ group accounts for the remaining 600 extra orders (3,345 - 2,745), which fits a thin tail.
with order_counts as (
    select c.customer_unique_id,
           count(distinct o.order_id) as order_count
    from orders o
    join customers c on c.customer_id = o.customer_id
    group by c.customer_unique_id
)
select case when order_count = 1 then '1 order'
            when order_count = 2 then '2 orders'
            else '3+ orders' end as bucket,
       count(*) as customers
from order_counts
group by 1
order by min(order_count);

-- Step 3: share of people who came back
-- Tests: what percentage of customers placed 2 or more orders.
-- Found: 2,997 of 96,096 people (3.12%) placed 2 or more orders, so 96.88% bought only once.
--        Note: 100.0 (not 100) is needed, otherwise integer division truncates the result to 3.
with order_counts as (
    select c.customer_unique_id,
           count(distinct o.order_id) as order_count
    from orders o
    join customers c on c.customer_id = o.customer_id
    group by c.customer_unique_id
)
select count(*) as people,
       count(*) filter (where order_count >= 2) as repeat_people,
       round(count(*) filter (where order_count >= 2) * 100.0 / count(*), 2) as pct_repeat
from order_counts;


/*
Checks:
  - Bucket counts sum to 96,096 (93,099 + 2,745 + 252): every person is in exactly one bucket.
  - People with 2+ orders (2,997) are below the upper bound of 3,345 (99,441 - 96,096).
  - Extra orders tie out: 2,745 (2-order group) + 600 (3+ group) = 3,345.
  - Order counts sum to 99,441, so no order was lost or duplicated by the join.

Limitations:
  - All statuses are counted, so a person with one canceled and one real order counts as a repeat customer.
  - The data covers about two years, so someone who would return later is counted as a one-time buyer.
*/