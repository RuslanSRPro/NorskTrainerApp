SELECT public.d10_naob_search_listing_put_v1(' Fare ', '{"entries":[{"slug":"fare_1","pos":"verb"}]}');
SELECT public.d10_naob_search_listing_get_v1('fare', now() - interval '1 minute') IS NOT NULL AS reused_in_this_analysis,
       public.d10_naob_search_listing_get_v1('fare', now() + interval '1 minute') IS NULL AS older_than_job_not_reused;
