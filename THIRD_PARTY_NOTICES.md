# Third-party notices

The [LICENSE](LICENSE) of this repository covers the author's own work only. The material below
belongs to others and stays under its own terms. Check the linked source before reusing any of it.

## Data

| Material | Where it is used | Source |
| --- | --- | --- |
| Crash Report Sampling System (CRSS), 2019–2024 | `road_accident_ml_starter/data/crss/crss_persons.parquet`, model training, `us_stats.json` | US National Highway Traffic Safety Administration ([NHTSA](https://www.nhtsa.gov/crash-data-systems/crash-report-sampling-system)) |
| Estimated road traffic death rate (`RS_198`) | `world_stats.json` | World Health Organization, [Global Health Observatory](https://www.who.int/data/gho) |
| Total population (`SP.POP.TOTL`) | `world_stats.json` | [World Bank Open Data](https://data.worldbank.org/indicator/SP.POP.TOTL) |
| Country borders | `world_geo.json` | [datasets/geo-countries](https://github.com/datasets/geo-countries), based on Natural Earth |

Death counts per country are derived in this project (WHO rate × World Bank population ÷ 100,000).
They are not official WHO counts. None of these organisations endorses this project.

## Video clips

The clips in `RoadRiskAtlas/Resources/videos/` come from Wikimedia Commons. They were converted to MP4,
and some were trimmed. In `dashcam_hit_and_run_rollover.mp4`, a company name and phone number are blurred.
Some clips show real crashes in which people were killed or badly hurt.

| File | Published by | Licence stated by the source | Page |
| --- | --- | --- | --- |
| `cctv_fatal_suv_pedestrian.mp4` | LAPD | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:Fatal_Hit_and_Run_Traffic_Collision_NR24134dm.webm>) |
| `cctv_fatal_fallen_pedestrian.mp4` | LAPD | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:Pedestrian_killed_in_Hit_and_Run_Traffic_Collision_NR24121ktdm.webm>) |
| `cctv_severe_pedestrian.mp4` | LAPD | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:Severe_Hit_and_Run_Traffic_Collision_Involving_a_Pedestrian.webm>) |
| `cctv_severe_turning_car.mp4` | LAPD | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:Hit_and_Run_Leaves_One_Severely_Injured_-_NR24259dc.webm>) |
| `bodycam_tow_truck_ramp.mp4` | PoliceActivity | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:Car_Launches_Off_Tow_Truck_Ramp_in_Lowndes_County,_Georgia.webm>) |
| `dashcam_rear_end_truck.mp4` | Wikimedia Commons uploader | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:The_speeding_car_rear-ended_into_the_truck_in_front,_and_the_front_hood_was_blown_open.webm>) |
| `dashcam_lane_change.mp4` | Wikimedia Commons uploader | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:The_van_in_front_suddenly_changed_lanes_and_caused_the_vehicle_to_rear-end_collision.webm>) |
| `dashcam_highway_pileup.mp4` | Wikimedia Commons uploader | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:Multiple_cars_rear-end_collision_on_highway.webm>) |
| `dashcam_motorcycle_van.mp4` | Wikimedia Commons uploader | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:Speeding_electric_motorcycle_crashes_into_silver-gray_van.webm>) |
| `dashcam_wheel_launch.mp4` | Wikimedia Commons uploader | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:INSANE_Car_Crash_caught_on_TeslaCam-_Kia_Soul_flying_through_air!.webm>) |
| `dashcam_hit_and_run_rollover.mp4` | Wikimedia Commons uploader | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:Dangerous_Hit_and_Run_Driver_causes_car_to_roll_over_multiple_times_in_Virginia.webm>) |
| `dashcam_snow_truck.mp4` | Wikimedia Commons uploader | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:400_SB_Crash.webm>) |
| `dashcam_crosswalk.mp4` | Wikimedia Commons uploader | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:The_car_hit_the_woman_crossing_the_zebra_crossing_and_the_white_car_on_the_left_at_the_exit_of_the_roundabout_at_the_same_time.webm>) |
| `dashcam_exit_divider.mp4` | Wikimedia Commons uploader | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:White_cars_hit_the_lane_divider_at_high_speed_on_the_highway.webm>) |
| `dashcam_police_stop.mp4` | Wikimedia Commons uploader | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:Officer_Asks_Lady_To_Step_To_Roadside_Seconds_Before_Crash_-_2000.webm>) |
| `cctv_motorcycle_junction.mp4` | Turkish National Police (EGM) | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:EGM_TEMMUZ_2022_Kaza_1.webm>) |
| `cctv_truck_low_bridge.mp4` | yovo68 (11foot8 channel) | CC BY 3.0; trimmed from the original | [Source](<https://commons.wikimedia.org/wiki/File:Boxtruck_carnage_on_Friday_the_13th_at_the_11foot8_bridge.webm>) |
| `cctv_van_building.mp4` | Wikimedia Commons uploader | Public domain per Commons | [Source](<https://commons.wikimedia.org/wiki/File:The_van_crashed_into_the_building.webm>) |
| `nhtsa_frontal_barrier.mp4` | NHTSA | Public domain (US government work) | [Source](<https://commons.wikimedia.org/wiki/File:NHTSA_Crash_Test_of_the_2006_Honda_Ridgeline.ogv>) |

The low-bridge clip is used under [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).

## Images

Country flags in `RoadRiskAtlas/Resources/flags/` are national symbols and are not claimed as the author's work.

## Software

PyTorch, CatBoost, NumPy, pandas, SciPy, scikit-learn, PyArrow and pytest are installed from PyPI and are not
included here; each has its own licence. The app also uses Apple's system frameworks. Apple, macOS,
SwiftUI and Xcode are trademarks of Apple Inc.
