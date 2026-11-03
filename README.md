# Proposal

Data Science Senior Project Proposal
Grace Cook


Personal Background

I have completed CSE 450, I’m currently enrolled in MATH 488, and I plan to take MATH 425 next semester. I have built automated data pipelines for ecommerce business to power visualization tools. I would love to continue doing this for ecommerce businesses, or for businesses related to environment and human health. 

Project Background

I have a personal interest in watershed quality and the impact it has on human health. Watershed health is impacted by many factors, including external environmental conditions. I hope to explore how heavy rainfall and streamflow surges affect water quality indicators within a watershed, and how quickly these indicators recover.

I plan to use the free USGS Water Data API to collect frequently updated measurements of streamflow, gage height, and water quality indicators such as turbidity, temperature, dissolved oxygen, and pH. I will combine this data with precipitation data retrieved from the free NOAA and/or National Weather service APIs. I hope that historical data from these sources will support an interesting and informative analysis of past environmental events, while newly published observations will feed a live, automated pipeline that integrates, monitors, and presents changing watershed conditions.

Domain to Investigate

I will need to study watershed hydrology and how precipitation, runoff, and streamflow relate to changes in water quality. I will also need to expand my existing data engineering knowledge by studying how to design a warehouse for environmental time series data and account for factors like delayed data, measurements that are corrected after publication, or changes to monitoring stations. 

Proposed Deliverables

Explore USGS monitoring system data and narrow down on a single watershed that has sufficient historical and frequently updated data. 
Create a python package for retrieving, validating, and transforming USGS and NOAA/NWS data.
Design a dimensional warehouse (Big Query or Snowflake) that integrates streamflow, water quality data, and weather data.
Load historical observations into the warehouse and implement incremental loading for newly published data.
Build a workflow (in Airflow) that schedules and monitors Python and SQL processes.
Develop analytical methods for identifying patterns like rainfall and high-flow events and measuring changes in water quality and recovery.  
Create a dashboard (Streamlit or R Shiny?) presenting current conditions, historical trends, event comparisons, and statistical visualizations.
Implement checks and pipeline monitoring for missing, delayed, corrected, or failed data.

