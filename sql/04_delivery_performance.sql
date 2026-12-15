/*
Q4: Delivery performance by customer state
Question: How long do deliveries take in each customer state, and how often are they late?

Definitions:
  - orders used: order_status = 'delivered' AND order_delivered_customer_date is not null
    (DECISIONS.md entries 4 and 5). Delivery questions only count orders that actually arrived.
  - state = customers.customer_state (where the customer is, because delivery goes to the customer).
  - delivery days = (delivered timestamp - purchase timestamp) in fractional days,
    calculated with EXTRACT(EPOCH ...) / 86400.
  - late = delivered DATE is after the estimated DATE. Only dates are compared, because the
    estimated date always has time 00:00:00, so an order delivered on the estimated day is on time.
  - % late = late orders / delivered orders in the state * 100.
Minimum orders: states need at least 100 delivered orders to be shown (HAVING). In a small state
  one late order moves % late by several points, so the figures would say little.
Dates: all dates are used.

Assumptions / notes:
  - order_items is not joined. One row per order is the grain, and a join to items would repeat
    multi-item orders and distort averages and percentages.
  - customer_id is unique per order (99,441 rows, 99,441 distinct), so the join from orders to
    customers cannot multiply rows.
  - Delivery days start at the purchase timestamp, so they include payment approval and seller
    handling time, not only carrier time.
*/


-- Step 1: one row per delivered order with its customer state and delivery days
-- Tests: that the filter and the join give one row per delivered order, and the days are correct.
-- Found: 96,470 rows, matching 96,478 delivered orders minus 8 with no delivered date.
--        Estimated delivery dates always have time 00:00:00, so late is judged on dates only.
--        No negative delivery days. The largest is 209.63 days.
select o.order_id,
       c.customer_state,
       o.order_purchase_timestamp,
       o.order_delivered_customer_date,
       o.order_estimated_delivery_date,
       round((extract(epoch from (o.order_delivered_customer_date - o.order_purchase_timestamp)) / 86400)::numeric, 2)
           as delivery_days
from orders o
join customers c on o.customer_id = c.customer_id
where o.order_status = 'delivered'
  and o.order_delivered_customer_date is not null;


-- Step 2: orders and average delivery days per customer state
-- Tests: which states wait longest for deliveries.
-- Found: 27 states in the result. Slowest: RR at 29.39 days. Fastest: SP at 8.76 days.
--        Smallest state by order count: RR (41 orders), whose average is the least reliable.
--        Averages can be pulled up by a few very slow orders (see Check 2).
with delivered_orders as (
    select o.order_id,
           c.customer_state,
           round((extract(epoch from (o.order_delivered_customer_date - o.order_purchase_timestamp)) / 86400)::numeric, 2)
               as delivery_days
    from orders o
    join customers c on o.customer_id = c.customer_id
    where o.order_status = 'delivered'
      and o.order_delivered_customer_date is not null
)
select customer_state,
       count(*) as orders,
       round(avg(delivery_days), 2) as avg_delivery_days
from delivered_orders
group by customer_state
order by avg_delivery_days desc;


-- Step 3: add % late and keep only states with at least 100 delivered orders
-- Tests: which states have the highest share of late deliveries, among states large enough to trust.
-- Found: 24 states remain after HAVING, 3 dropped (see Check 3).
--        Highest % late: AL at 21.41%. Lowest: AM at 2.76%.
--        Slowest state by average days: AM. Highest % late: AL.
with delivered_orders as (
    select o.order_id,
           c.customer_state,
           o.order_delivered_customer_date,
           o.order_estimated_delivery_date,
           round((extract(epoch from (o.order_delivered_customer_date - o.order_purchase_timestamp)) / 86400)::numeric, 2)
               as delivery_days
    from orders o
    join customers c on o.customer_id = c.customer_id
    where o.order_status = 'delivered'
      and o.order_delivered_customer_date is not null
)
select customer_state,
       count(*) as orders,
       round(avg(delivery_days), 2) as avg_delivery_days,
       round(count(*) filter (where order_delivered_customer_date::date > order_estimated_delivery_date::date)
             * 100.0 / count(*), 2) as pct_late
from delivered_orders
group by customer_state
having count(*) >= 100
order by pct_late desc;


-- Check 1: row count
-- Tests: that no join multiplied or dropped orders.
-- Found: 96,470, one row per delivered order.
select count(*) as delivered_orders_with_date
from orders o
join customers c on o.customer_id = c.customer_id
where o.order_status = 'delivered'
  and o.order_delivered_customer_date is not null;


-- Check 2: very slow deliveries
-- Tests: how many delivered orders took more than 100 days.
-- Found: 64 orders took more than 100 days (maximum 209.63). These outliers can pull a state's average up.
select count(*) as orders_over_100_days
from orders o
where o.order_status = 'delivered'
  and o.order_delivered_customer_date is not null
  and o.order_delivered_customer_date - o.order_purchase_timestamp > interval '100 days';


-- Check 3: states dropped by the 100-order threshold
-- Tests: which states are removed by HAVING and how many orders they cover.
-- Found: 3 states dropped, covering 188 orders in total. RR with 41 orders, AP with 67 orders and AC with 80 orders.
select c.customer_state, count(*) as orders
from orders o
join customers c on o.customer_id = c.customer_id
where o.order_status = 'delivered'
  and o.order_delivered_customer_date is not null
group by c.customer_state
having count(*) < 100
order by orders;


/*
Checks:
  - Orders across the 27 states in Step 2 sum to 96,470 (matches Check 1).
  - The late rule was tested on one order delivered on the estimated day: counted as on time.
  - One state hand-checked: late orders counted separately match pct_late.

Limitations:
  - States under 100 delivered orders are excluded, and they are small, remote states.
  - Averages are sensitive to the 64 orders over 100 days.
  - Delivery days include seller handling time, not just carrier time.
  - Late is measured against the estimated date that Olist itself sets.
*/