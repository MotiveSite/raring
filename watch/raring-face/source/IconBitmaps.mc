// Written by scripts/watch-icons.py from icons/*.svg.
import Toybox.Lang;

// Each icon's id indexes IconBitmaps.
module Icons {
    const HEART = 0;
    const BATT = 1;
    const CAL = 2;
    const SUN8 = 3;
    const SUN = 4;
    const PARTLY = 5;
    const CLOUD = 6;
    const RAIN = 7;
    const SNOW = 8;
    const SUNRISE = 9;
    const SUNSET = 10;
    const SOLAR = 11;
    const STEPS = 12;
    const BB = 13;
    const SLEEP = 14;
    const ALT = 15;
    const NOTIF = 16;
    const FLOORS = 17;
    const IMIN = 18;
    const KCAL = 19;
    const PRESS = 20;
    const SPO2 = 21;
    const RESP = 22;
    const RTIME = 23;
    const VO2R = 24;
    const VO2B = 25;
    const PHONE_OFF = 26;
    const DND = 27;
}

// Each icon's width and first plus last ink row, and its bitmaps.
module IconBitmaps {
    const WIDTH = [14, 17, 18, 24, 16, 15, 16, 16, 16, 16, 16, 16, 12, 10, 8, 16, 15, 14, 16, 14, 16, 16, 16, 14, 15, 16, 16, 16]b;
    const ROWS = [13, 10, 16, 23, 15, 12, 10, 15, 15, 13, 13, 15, 13, 13, 11, 11, 14, 13, 15, 15, 12, 15, 15, 14, 14, 15, 15, 15]b;
    const WHITE = [Rez.Drawables.Icon_HEART_w, Rez.Drawables.Icon_BATT_w, Rez.Drawables.Icon_CAL_w, Rez.Drawables.Icon_SUN8_w, Rez.Drawables.Icon_SUN_w, Rez.Drawables.Icon_PARTLY_w, Rez.Drawables.Icon_CLOUD_w, Rez.Drawables.Icon_RAIN_w, Rez.Drawables.Icon_SNOW_w, Rez.Drawables.Icon_SUNRISE_w, Rez.Drawables.Icon_SUNSET_w, Rez.Drawables.Icon_SOLAR_w, Rez.Drawables.Icon_STEPS_w, Rez.Drawables.Icon_BB_w, Rez.Drawables.Icon_SLEEP_w, Rez.Drawables.Icon_ALT_w, Rez.Drawables.Icon_NOTIF_w, Rez.Drawables.Icon_FLOORS_w, Rez.Drawables.Icon_IMIN_w, Rez.Drawables.Icon_KCAL_w, Rez.Drawables.Icon_PRESS_w, Rez.Drawables.Icon_SPO2_w, Rez.Drawables.Icon_RESP_w, Rez.Drawables.Icon_RTIME_w, Rez.Drawables.Icon_VO2R_w, Rez.Drawables.Icon_VO2B_w, Rez.Drawables.Icon_PHONE_OFF_w, Rez.Drawables.Icon_DND_w];
    const BLACK = [Rez.Drawables.Icon_HEART_k, Rez.Drawables.Icon_BATT_k, Rez.Drawables.Icon_CAL_k, Rez.Drawables.Icon_SUN8_k, Rez.Drawables.Icon_SUN_k, Rez.Drawables.Icon_PARTLY_k, Rez.Drawables.Icon_CLOUD_k, Rez.Drawables.Icon_RAIN_k, Rez.Drawables.Icon_SNOW_k, Rez.Drawables.Icon_SUNRISE_k, Rez.Drawables.Icon_SUNSET_k, Rez.Drawables.Icon_SOLAR_k, Rez.Drawables.Icon_STEPS_k, Rez.Drawables.Icon_BB_k, Rez.Drawables.Icon_SLEEP_k, Rez.Drawables.Icon_ALT_k, Rez.Drawables.Icon_NOTIF_k, Rez.Drawables.Icon_FLOORS_k, Rez.Drawables.Icon_IMIN_k, Rez.Drawables.Icon_KCAL_k, Rez.Drawables.Icon_PRESS_k, Rez.Drawables.Icon_SPO2_k, Rez.Drawables.Icon_RESP_k, Rez.Drawables.Icon_RTIME_k, Rez.Drawables.Icon_VO2R_k, Rez.Drawables.Icon_VO2B_k, Rez.Drawables.Icon_PHONE_OFF_k, Rez.Drawables.Icon_DND_k];
}
