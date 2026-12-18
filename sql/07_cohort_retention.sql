/*
Q7: Cohort retention
Question: Of the customers who first bought in a given month, how many bought again 1, 2, ... months later?

Definitions:
  - person = customers.customer_unique_id (DECISIONS.md entry 2).
  - orders counted: all orders, any status (consistent with Q6, entry 13).
  - cohort month = month of the person's first order: date_trunc('month', min(order_purchase_timestamp)).
  - months since = (year diff) * 12 + (month diff) between the order month and the cohort month.
  - active customers = COUNT(DISTINCT customer_unique_id) with an order in that month.
  - cohort size = active customers at month 0.
  - retention % = active customers / cohort size * 100.
Cohorts shown: Jan 2017 to Aug 2018. Months since shown: 0 to 6.

Assumptions / notes:
  - Later cohorts have had less time to return (right-censoring), so high month numbers for
    recent cohorts are missing data, not low retention.
  - Retention after month 0 is expected to be very low (Q6: 3.12% ever came back).
  - Cohorts are computed on everyone, and only Jan 2017 to Aug 2018 are displayed.
*/


-- Step 1: one row per person with their cohort month
-- Tests: that grouping by customer_unique_id gives one row per person, with the month of their first order.
-- Found: 96,096 rows. Earliest cohort: 2016-09. Latest cohort: 2018-10.
--        Cohort months with fewer than 100 people: 2016-09, 2016-12, 2018-09, 2018-10.
with customer_cohort as (
    select c.customer_unique_id,
           date_trunc('month', min(o.order_purchase_timestamp)) as cohort_month
    from customers c
    join orders o on c.customer_id = o.customer_id
    group by c.customer_unique_id
)
select * from customer_cohort;

-- Check 1: people per cohort month
-- Tests: cohort sizes, and which months are too thin to show.
-- Found: cohorts under 100 people: 2016-09 (4), 2016-12 (1), 2018-09 (5), 2018-10 (1).
--        There is no Nov 2016 cohort, because there were no orders that month.
with customer_cohort as (
    select c.customer_unique_id,
           date_trunc('month', min(o.order_purchase_timestamp)) as cohort_month
    from customers c
    join orders o on c.customer_id = o.customer_id
    group by c.customer_unique_id
)
select cohort_month, count(*) as people
from customer_cohort
group by cohort_month
order by cohort_month;


-- Step 2: every order with its person's cohort month and months since
-- Tests: that each order gets exactly one cohort month, and months_since is never negative.
-- Found: 99,441 rows (one per order). Minimum months_since 0, maximum 20.
with customer_cohort as (
    select c.customer_unique_id,
           date_trunc('month', min(o.order_purchase_timestamp)) as cohort_month
    from customers c
    join orders o on c.customer_id = o.customer_id
    group by c.customer_unique_id
),
customer_orders as (
    select c.customer_unique_id,
           date_trunc('month', o.order_purchase_timestamp) as order_month
    from customers c
    join orders o on c.customer_id = o.customer_id
)
select co.customer_unique_id,
       cc.cohort_month,
       co.order_month,
       (extract(year from co.order_month) - extract(year from cc.cohort_month)) * 12
       + (extract(month from co.order_month) - extract(month from cc.cohort_month)) as months_since
from customer_orders co
join customer_cohort cc on cc.customer_unique_id = co.customer_unique_id;


-- Check 2: months_since sanity
-- Tests: row count, range, and that no order falls before its cohort month.
-- Found: 99,441 rows, min 0, max 20, negative count: 0.
with customer_cohort as (
    select c.customer_unique_id,
           date_trunc('month', min(o.order_purchase_timestamp)) as cohort_month
    from customers c
    join orders o on c.customer_id = o.customer_id
    group by c.customer_unique_id
),
customer_orders as (
    select c.customer_unique_id,
           date_trunc('month', o.order_purchase_timestamp) as order_month
    from customers c
    join orders o on c.customer_id = o.customer_id
),
m as (
    select (extract(year from co.order_month) - extract(year from cc.cohort_month)) * 12
           + (extract(month from co.order_month) - extract(month from cc.cohort_month)) as months_since
    from customer_orders co
    join customer_cohort cc on cc.customer_unique_id = co.customer_unique_id
)
select count(*) as rows_total,
       min(months_since) as min_m,
       max(months_since) as max_m,
       count(*) filter (where months_since < 0) as negatives
from m;


-- Check 3: Sep 2018 orders by cohort
-- Tests: how many of the Sep 2018 orders come from people whose first order was earlier.
-- Found: the 16 orders in Sep 2018 come from the 2018-09 cohort (5 orders), the 2018-08 cohort (9)
--        and the 2018-07 cohort (2). So 11 of 16 are orders by people who had bought before,
--        which explains the tiny Sep 2018 cohort of 5. The month is partial, so it is excluded from the display.
with customer_cohort as (
    select c.customer_unique_id,
           date_trunc('month', min(o.order_purchase_timestamp)) as cohort_month
    from customers c
    join orders o on c.customer_id = o.customer_id
    group by c.customer_unique_id
)
select cc.cohort_month, count(*) as orders_in_sep_2018
from orders o
join customers c on c.customer_id = o.customer_id
join customer_cohort cc on cc.customer_unique_id = c.customer_unique_id
where date_trunc('month', o.order_purchase_timestamp) = '2018-09-01'
group by cc.cohort_month
order by cc.cohort_month;



-- Step 3: active people per cohort and month since first order
-- Tests: how many distinct people from each cohort ordered in each month after their first.
-- Found: month 0 is the cohort size (764 for Jan 2017, 7,304 for Nov 2017). Returns after month 0
--        are tiny: for example Jan 2017 had 3 people back in month 1, Nov 2017 had 40.
--        Recent cohorts have fewer months because the data ends in Aug 2018 (right-censoring).
--        Some cohort/month cells are missing (for example Jun 2018 month 3), meaning zero
--        returning people, not an error. Aug 2018 month 1 (7) falls in the partial Sep 2018.
with customer_cohort as (
    select c.customer_unique_id,
           date_trunc('month', min(o.order_purchase_timestamp)) as cohort_month
    from customers c
    join orders o on c.customer_id = o.customer_id
    group by c.customer_unique_id
),
customer_orders as (
    select c.customer_unique_id,
           date_trunc('month', o.order_purchase_timestamp) as order_month
    from customers c
    join orders o on c.customer_id = o.customer_id
),
cohort_activity as (
    select cc.cohort_month,
           co.customer_unique_id,
           (extract(year from co.order_month) - extract(year from cc.cohort_month)) * 12
           + (extract(month from co.order_month) - extract(month from cc.cohort_month)) as months_since
    from customer_orders co
    join customer_cohort cc on cc.customer_unique_id = co.customer_unique_id
)
select cohort_month,
       months_since,
       count(distinct customer_unique_id) as active_customers
from cohort_activity
where cohort_month between '2017-01-01' and '2018-08-01'
  and months_since between 0 and 6
group by cohort_month, months_since
order by cohort_month, months_since;


-- Step 4: retention % by cohort and months since first order
-- Tests: what share of each cohort ordered again 0 to 6 months after their first order.
-- Found: month 0 is 100% for every cohort (cohort size = month-0 active customers, matches Check 1).
--        Month-1 retention ranges from 0.23% (Feb 2017) to 0.72% (Jul 2018), and later months
--        stay between about 0.02% and 0.5%. No cohort shows a real decay curve, because almost
--        nobody returns (consistent with Q6: 3.12% ever came back).
--        Only cells whose calendar month is Aug 2018 or earlier are kept, because Sep and Oct 2018
--        are partial months. This removes Jun 2018 month 4, Jul 2018 month 2 and Aug 2018 months 1-2.
--        Missing cells (for example Jun 2018 month 3) mean zero returning people, not an error.
with customer_cohort as (
    select c.customer_unique_id,
           date_trunc('month', min(o.order_purchase_timestamp)) as cohort_month
    from customers c
    join orders o on c.customer_id = o.customer_id
    group by c.customer_unique_id
),
customer_orders as (
    select c.customer_unique_id,
           date_trunc('month', o.order_purchase_timestamp) as order_month
    from customers c
    join orders o on c.customer_id = o.customer_id
),
cohort_activity as (
    select cc.cohort_month,
           co.customer_unique_id,
           (extract(year from co.order_month) - extract(year from cc.cohort_month)) * 12
           + (extract(month from co.order_month) - extract(month from cc.cohort_month)) as months_since
    from customer_orders co
    join customer_cohort cc on cc.customer_unique_id = co.customer_unique_id
),
cohort_retention as (
    select cohort_month,
           months_since,
           count(distinct customer_unique_id) as active_customers
    from cohort_activity
    where cohort_month between '2017-01-01' and '2018-08-01'
      and months_since between 0 and 6
      and cohort_month + months_since * interval '1 month' <= '2018-08-01'
    group by cohort_month, months_since
),
with_size as (
    select *,
           max(active_customers) filter (where months_since = 0)
               over (partition by cohort_month) as cohort_size
    from cohort_retention
)
select cohort_month,
       months_since,
       active_customers,
       cohort_size,
       round(active_customers * 100.0 / cohort_size, 2) as retention_pct
from with_size
order by cohort_month, months_since;


-- Check 4: overall month-1 retention
-- Tests: one headline number, pooled across cohorts (total returners / total cohort members).
-- Found: 0.51%. Cohorts Jan 2017 to Jul 2018 are used,
--        because the Aug 2018 cohort's month 1 falls in the partial Sep 2018.
with customer_cohort as (
    select c.customer_unique_id,
           date_trunc('month', min(o.order_purchase_timestamp)) as cohort_month
    from customers c
    join orders o on c.customer_id = o.customer_id
    group by c.customer_unique_id
),
customer_orders as (
    select c.customer_unique_id,
           date_trunc('month', o.order_purchase_timestamp) as order_month
    from customers c
    join orders o on c.customer_id = o.customer_id
)
select count(distinct cc.customer_unique_id) as cohort_people,
       count(distinct cc.customer_unique_id) filter (
           where co.order_month = cc.cohort_month + interval '1 month') as returned_month_1,
       round(count(distinct cc.customer_unique_id) filter (
           where co.order_month = cc.cohort_month + interval '1 month') * 100.0
           / count(distinct cc.customer_unique_id), 2) as pct_month_1
from customer_cohort cc
join customer_orders co on co.customer_unique_id = cc.customer_unique_id
where cc.cohort_month between '2017-01-01' and '2018-07-01';


/*
Checks:
  - Every months_since = 0 row has retention_pct = 100.00.
  - cohort_size matches the cohort sizes in Check 1 (for example 764 for Jan 2017, 7,304 for Nov 2017).
  - months_since has no negatives (Check 2), and every order has exactly one cohort (99,441 rows).
  - Cells in the partial months Sep and Oct 2018 are removed.

Limitations:
  - Retention is tiny everywhere, so single cells are small counts (often under 20 people)
    and move a lot with one or two customers.
  - Recent cohorts have fewer months of history (right-censoring), so they cannot be compared
    with early cohorts at high month numbers.
  - All statuses are counted, so a canceled first order still places someone in a cohort.
  - "Active" means any order that month, not necessarily a completed purchase.
*/