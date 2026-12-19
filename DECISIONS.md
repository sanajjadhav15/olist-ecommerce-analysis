# DECISIONS.md

A log of data problems I found and the choices I made.

## 1. Revenue means seller sales, not Olist revenue
- **Saw:** order_items has price and freight_value, but no column for Olist's commission.
- **Problem:** I cannot calculate Olist's own revenue, so calling it "revenue" without a definition would mislead.
- **Options:** (a) call it Olist revenue, (b) define it as seller sales and state that.
- **Chose:** (b). Revenue = sum of item price (seller sales). Freight is reported separately, not mixed in, because it pays for shipping and is not the value of the product. I will state this in the README.

## 2. customer_id vs customer_unique_id
- **Saw:** customers has 99,441 rows and 99,441 distinct customer_id, but only 96,096 distinct customer_unique_id.
- **Problem:** customer_id is created per order, so counting it as "customers" would treat repeat buyers as new people. The gap (3,345) is orders placed by people who had ordered before.
- **Options:** use either column, or use customer_unique_id for people.
- **Chose:** customer_unique_id for anything about people (Q6, Q7, Q9). customer_id only as the join key from orders to customers.

## 3. Grain of order_items, order_payments and order_reviews
- **Saw:**
  - order_items: 112,650 rows, 98,666 distinct orders. 9,803 orders (about 9.9%) have more than one item, max 21. No quantity column: 3 units means 3 rows.
  - order_payments: 103,886 rows, 99,440 distinct orders. Split payments (for example voucher plus card) create several rows per order.
  - order_reviews: 99,224 rows, 98,673 distinct order_id, 98,410 distinct review_id. Some orders have several reviews.
  - Orders with no match: 775 with no items (603 unavailable, 164 canceled, 5 created, 2 invoiced, 1 shipped), 1 with no payment row, 768 with no review.
- **Problem:** joining these tables directly to orders multiplies rows unevenly (only multi-row orders are inflated), so order-level totals would be wrong. Inner joins also silently drop orders with no match.
- **Options:** join directly and fix later, or aggregate each table to one row per order first.
- **Chose:** aggregate to order level before joining, start from orders with LEFT JOIN where orders with no match matter, and compare COUNT(*) before and after every join. Sum a column only if its own table has not been multiplied by another join. Grain: order_items = order_id + order_item_id, order_payments = order_id + payment_sequential, order_reviews = review_id + order_id.

## 4. A review does not mean the order was delivered
- **Saw:** the dataset description says the survey is sent on delivery or when the estimated date passes, whichever is first.
- **Problem:** I had assumed a review implies delivery, which is false.
- **Options:** treat all reviews equally, or restrict delivery analysis to delivered orders with a delivered date.
- **Chose:** for Q4 and Q5, use only delivered orders with a delivered date.

## 5. Delivered orders with missing dates
- **Saw:** among 96,478 delivered orders, 8 have no order_delivered_customer_date, 14 have no approved date, and 2 have no carrier date.
- **Problem:** delivery days and lateness cannot be calculated without the customer date, and a status filter alone would let those rows in.
- **Options:** keep them and get NULLs, or filter on the date being not null.
- **Chose:** filter on order_delivered_customer_date is not null (excludes 8) for Q4 and Q5. Approved and carrier dates are not used there, so those gaps do not matter unless I later split delays into seller time and carrier time.

## 6. Order statuses and thin months
- **Saw:** 8 statuses: delivered 96,478, shipped 1,107, canceled 625, unavailable 609, invoiced 314, processing 301, created 5, approved 2. Data runs from 2016-09 to 2018-10. Sep 2016 has 4 orders, Oct 2016 324, Nov 2016 none, Dec 2016 1, Sep 2018 16, Oct 2018 4.
- **Problem:** canceled and unavailable orders are not real sales. Thin months show fake growth or decline. LAG compares with the previous row, not the previous calendar month, so a gap in the series makes the growth figure meaningless.
- **Options:** (a) include all statuses, (b) delivered only, (c) exclude only canceled and unavailable. For months: keep everything, drop only empty months, or use a minimum-orders rule and a contiguous series.
- **Chose:** (c) for revenue questions (Q1, Q2, Q3), because shipped, invoiced and processing orders are real sales in progress and the 775 orders with no items add no revenue anyway. For trend questions (Q1, Q7, Q8), use only months with at least 100 orders and keep the series contiguous: Jan 2017 to Aug 2018. Oct 2016 is excluded because Nov and Dec 2016 break the series. Delivery questions (Q4, Q5) use a separate rule: delivered with a delivered date (entry 5).

## 7. Duplicate reviews per order
- **Saw:** 551 extra review rows because some orders have more than one review.
- **Problem:** joining reviews directly would duplicate those orders in Q5 and distort average scores.
- **Options:** keep the latest, keep the earliest, or average the scores.
- **Chose:** keep the latest review per order by review_creation_date, with review_answer_timestamp as the tie-breaker (ROW_NUMBER, rn = 1), because the latest reflects the customer's final opinion. Averaging would create scores that nobody actually gave.

## 8. review_id repeats across different orders
- **Saw:** 814 extra rows because some review_id values appear more than once. The pair review_id + order_id is unique. The repeated IDs sit on different orders placed by the same person (same customer_unique_id) at close purchase times, with the same score.
- **Problem:** review_id alone is not a key. Treating it as unique would undercount reviews or break joins.
- **Options:** deduplicate on review_id, or deduplicate per order_id.
- **Chose:** deduplicate per order_id (entry 7), since Q5 analyses orders. Each of those orders did receive that review, so keeping the review on each order is consistent. The limitation: one review may cover several orders, so those orders are not fully independent observations.

## 9. Uncategorised and untranslated product categories
- **Saw:** 610 products have no category name, and 2 categories (pc_gamer and portateis_cozinha_e_preparadores_de_alimentos) have no English translation. The category join is many-to-one (71 translation rows, 71 distinct names).
- **Problem:** an inner join would silently drop the revenue of uncategorised products, and the 2 untranslated categories would show NULL names.
- **Options:** inner join and lose that revenue, label them 'Other', or keep them with a fallback label and report them separately.
- **Chose:** left joins with COALESCE (English name, then Portuguese name, then 'Uncategorised'). Uncategorised revenue is R$178,572.55, ranked 21st, so it does not displace a top-10 category. Percentages use the revenue of all categories, including Uncategorised, as the denominator.

## 10. Ranking sellers: RANK and no minimum order count (Q3)
- **Saw:** two sellers in a state can have exactly the same revenue, and a seller with very few orders can still rank high on revenue.
- **Problem:** ROW_NUMBER would cut tied sellers arbitrarily. DENSE_RANK would return extra rows after a tie. A minimum-order rule would answer a different question ("consistent sellers") and could leave small states empty.
- **Options:** ROW_NUMBER, RANK or DENSE_RANK; with or without a minimum order count.
- **Chose:** RANK over revenue within seller_state, keeping rank <= 3. Tied sellers share a rank, so a state can return more than 3 rows if the tie is at rank 3, and exactly 3 if the tie is at rank 2. No minimum order count, because the question is about revenue. The distinct order count is shown next to revenue so low-volume sellers are visible, and any such case is noted as a limitation.

## 11. How "late" is defined, and the minimum state size (Q4)
- **Saw:** order_estimated_delivery_date always has time 00:00:00, while delivered timestamps have a time of day. Some states have very few delivered orders (RR 41).
- **Problem:** comparing full timestamps would mark almost every delivery on the estimated day as late. In tiny states one late order moves % late by several points.
- **Options:** compare timestamps or dates; no minimum, or a minimum order count per state.
- **Chose:** compare dates only (delivered::date > estimated::date), so delivery on the estimated day is on time. Show only states with at least 100 delivered orders, which drops 3 states and 188 orders.

## 12. Delivery buckets and who counts as a reviewer (Q5)
- **Saw:** days late is a whole number of days (delivered date minus estimated date). 646 delivered orders have no review.
- **Problem:** bucket edges that overlap or leave gaps would double count or lose orders, and averaging over orders with no review is meaningless.
- **Options:** buckets by exact days or ranges; include or exclude orders with no review.
- **Chose:** four non-overlapping buckets (<= 0, 1-3, 4-7, 8+). Early and same-day deliveries count as on time. Averages and % 1-star use only orders with a review (95,824), and the 646 without one are reported separately.

## 13. Which orders count for repeat customers (Q6)
- **Saw:** the question is about coming back, and canceled or unavailable orders are still orders someone placed.
- **Problem:** filtering by status would answer a revenue question, and would also hide people who returned after a failed order.
- **Options:** all orders, or only completed orders (same filter as Q2 and Q3).
- **Chose:** all orders, using customer_unique_id as the person. A person with one canceled and one real order counts as a repeat customer, so the repeat rate is slightly generous. It is still low (3.12%), so the conclusion holds.

## 14. Which cohort cells to show (Q7)
- **Saw:** cohort months run from Sep 2016 to Oct 2018, but Sep to Dec 2016 and Sep to Oct 2018 have tiny cohorts. Some cohort/month cells fall in the partial months Sep and Oct 2018.
- **Problem:** tiny cohorts give meaningless percentages, and cells in partial months look like a retention drop when they are a data cutoff.
- **Options:** show everything, or restrict cohorts and cells.
- **Chose:** show cohorts Jan 2017 to Aug 2018 and months 0 to 6, and drop cells whose calendar month is after Aug 2018. Cohorts are still computed on everyone, so each person's first order is always the true first order in the data.

## 15. Zero-filled month grid and size threshold (Q8)
- **Saw:** a category with no sales in a month has no row, so LAG would compare across the gap. 8 of the 540 category-months (27 categories x 20 months) had no sales. Many of the 74 categories are tiny (the smallest earns R$283 in 20 months).
- **Problem:** LAG across a gap can create or hide a decline, and tiny categories fall three times by noise.
- **Options:** LAG on existing rows only, or a full category x month grid with zeros. For size: no filter, or a minimum total revenue.
- **Chose:** a full grid with revenue 0 for months without sales (a fall to zero counts, 0 to 0 does not), and only categories with at least R$100,000 total over the 20 months (27 of 74). The cutoff is a judgement call: R$50,000 would keep 35 categories.