/*
	Q5: Late delivery and review score
	Question: Do late deliveries get lower review scores?
	
	Definitions:
	  - orders used: order_status = 'delivered' AND order_delivered_customer_date is not null
	    (same delivery base as Q4), and having at least one review for the averages.
	  - one review per order: ROW_NUMBER() partitioned by order_id, ordered by review_creation_date
	    desc, then review_answer_timestamp desc, then review_id, keep rn = 1 (DECISIONS.md entry 7).
	  - days late = delivered DATE - estimated DATE.
	  - buckets: on time (<= 0), 1-3 days late, 4-7 days late, 8+ days late.
	  - % 1-star = orders with review_score = 1 / orders with a review in the bucket * 100.
	Dates: all dates are used.
	
	Assumptions / notes:
	  - Reviews are deduplicated in their own CTE (rn = 1) before the join, so no order is counted twice.
	  - 646 of the 96,470 delivered orders have no review. They are excluded from the averages
	    and counted separately (Check 3).
	  - Orders that leave a review are not a random sample, so averages describe reviewers only.
	  - ROW_NUMBER is used instead of RANK because RANK would give tied reviews the same rank,
	    so rn = 1 could keep two rows for one order. ROW_NUMBER always gives exactly one rn = 1.
	*/

-- Step 1: one review per order
-- Tests: that the dedup keeps exactly one review per order, the latest one.
-- Found: 98,673 rows, equal to the number of distinct order_id in order_reviews.
	with ranked_reviews as (
select
	order_id,
	           review_id,
	           review_score,
	           review_creation_date,
	           review_answer_timestamp,
	           row_number() over (
	               partition by order_id
order by
	review_creation_date desc,
	                        review_answer_timestamp desc,
	                        review_id
	           ) as rn
from
	order_reviews
	)
	select
	order_id,
	review_id,
	review_score,
	review_creation_date,
	review_answer_timestamp
from
	ranked_reviews
where
	rn = 1;

-- Check 1: row count after dedup
-- Tests: that the number of kept reviews equals the number of distinct orders with a review.
-- Found: 98,673 kept rows and 98,673 distinct orders, so no order has two rows.
	with ranked_reviews as (
select
	order_id,
	           row_number() over (
	               partition by order_id
order by
	review_creation_date desc,
	                        review_answer_timestamp desc,
	                        review_id
	           ) as rn
from
	order_reviews
	)
	select
	count(*) as kept_rows,
	       count(distinct order_id) as distinct_orders
from
	ranked_reviews
where
	rn = 1;

-- Check 2: the latest review is the one kept
-- Tests: that for an order with two reviews, rn = 1 is the later one.
-- Found: for order 565b0bdb5bfef65df5a23890967586f6, the row with rn = 1 is the later review.
	select
	order_id,
	review_id,
	review_score,
	review_creation_date,
	review_answer_timestamp,
	       row_number() over (
	           partition by order_id
order by
	review_creation_date desc,
	                    review_answer_timestamp desc,
	                    review_id
	       ) as rn
from
	order_reviews
where
	order_id = '565b0bdb5bfef65df5a23890967586f6'
order by
	rn;


-- Step 2: delivered orders with their one kept review and days late
-- Tests: that joining the deduplicated reviews gives one row per delivered order.
-- Found: 96,470 rows, equal to the number of delivered orders, so the join multiplied nothing.
--        The rn = 1 filter sits in its own CTE, so the LEFT JOIN keeps orders with no review.
	with ranked_reviews as (
select
	order_id,
	           review_score,
	           row_number() over (
	               partition by order_id
order by
	review_creation_date desc,
	                        review_answer_timestamp desc,
	                        review_id
	           ) as rn
from
	order_reviews
	),
	latest_reviews as (
select
	order_id,
	review_score
from
	ranked_reviews
where
	rn = 1
	),
	delivered_orders as (
select
	order_id,
	           order_delivered_customer_date,
	           order_estimated_delivery_date
from
	orders
where
	order_status = 'delivered'
	and order_delivered_customer_date is not null
	)
	select
	d.order_id,
	       d.order_delivered_customer_date,
	       d.order_estimated_delivery_date,
	       d.order_delivered_customer_date::date - d.order_estimated_delivery_date::date as days_late,
	       r.review_score
from
	delivered_orders d
left join latest_reviews r on
	d.order_id = r.order_id;

-- Check 3: coverage and range of days late
-- Tests: how many delivered orders have a review, and the range of days_late.
-- Found: 96,470 delivered orders, 646 without a review, so 95,824 with one.
--        days_late is negative for early deliveries and large and positive for the slowest.
--        Min: -147. Max: 188.
	with ranked_reviews as (
select
	order_id,
	           review_score,
	           row_number() over (
	               partition by order_id
order by
	review_creation_date desc,
	                        review_answer_timestamp desc,
	                        review_id
	           ) as rn
from
	order_reviews
	),
	latest_reviews as (
select
	order_id,
	review_score
from
	ranked_reviews
where
	rn = 1
	),
	delivered_orders as (
select
	order_id,
	           order_delivered_customer_date,
	           order_estimated_delivery_date
from
	orders
where
	order_status = 'delivered'
	and order_delivered_customer_date is not null
	)
	select
	count(*) as delivered_orders,
	       count(r.order_id) as with_review,
	       count(*) - count(r.order_id) as without_review,
	       min(d.order_delivered_customer_date::date - d.order_estimated_delivery_date::date) as min_days_late,
	       max(d.order_delivered_customer_date::date - d.order_estimated_delivery_date::date) as max_days_late
from
	delivered_orders d
left join latest_reviews r on
	d.order_id = r.order_id;


-- Step 3: orders, average review score and % 1-star by delivery bucket
-- Tests: whether later deliveries get lower review scores.
-- Found: 95,824 reviewed orders across the four buckets (matches Check 3).
--        On time (89,936 orders): average 4.29, 6.62% 1-star.
--        1-3 days late (1,870): average 3.29, 25.11% 1-star.
--        4-7 days late (1,802): average 2.10, 58.58% 1-star.
--        8+ days late (2,862): average 1.70, 69.87% 1-star.
--        Scores fall sharply as soon as an order is late, and keep falling through the first week.
--        The late buckets hold under 3,000 orders each, so their averages are less stable.
with ranked_reviews as (
select
	order_id,
	review_score,
	row_number() over (
               partition by order_id
order by
	review_creation_date desc,
	review_answer_timestamp desc,
	review_id
           ) as rn
from
	order_reviews
),
latest_reviews as (
select
	order_id,
	review_score
from
	ranked_reviews
where
	rn = 1
),
delivered_orders as (
select
	order_id,
	order_delivered_customer_date::date - order_estimated_delivery_date::date as days_late
from
	orders
where
	order_status = 'delivered'
	and order_delivered_customer_date is not null
),
bucketed as (
select
	d.order_id,
	r.review_score,
	case
		when d.days_late <= 0 then 1
		when d.days_late between 1 and 3 then 2
		when d.days_late between 4 and 7 then 3
		else 4
	end as bucket_no,
	case
		when d.days_late <= 0 then 'On time'
		when d.days_late between 1 and 3 then '1-3 days late'
		when d.days_late between 4 and 7 then '4-7 days late'
		else '8+ days late'
	end as delivery_bucket
from
	delivered_orders d
left join latest_reviews r on
	d.order_id = r.order_id
)
select
	delivery_bucket,
	count(*) as total_orders,
	count(review_score) as orders_with_reviews,
	round(avg(review_score), 2) as avg_review_score,
	round(count(*) filter (where review_score = 1) * 100.0
             / nullif(count(review_score), 0), 2) as pct_one_star
from
	bucketed
group by
	bucket_no,
	delivery_bucket
order by
	bucket_no;

/*
Checks:
  - Bucket counts sum to 96,470 (89,936 + 1,870 + 1,802 + 2,862): no order in two buckets or none.
  - Reviewed orders sum to 95,824, matching Check 3 (646 delivered orders have no review).
  - rn = 1 is filtered in its own CTE before the LEFT JOIN, so no order is counted twice.

Limitations:
  - Association, not causation: late orders may differ from on-time ones in other ways
    (state, seller, product).
  - Only reviewers are measured, and they are not a random sample.
  - The survey can go out when the estimated date passes, so some late orders may be rated
    before they arrive.
  - The three late buckets are small (under 3,000 orders each) next to the on-time bucket.
*/