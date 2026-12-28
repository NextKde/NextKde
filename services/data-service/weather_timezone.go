package main

import (
	"os"
	"regexp"
	"strconv"
	"strings"
)

// Every line names a zone's main city and where it is:
// "DE	+5230+01322	Europe/Berlin	most of Germany".
const zoneTablePath = "/usr/share/zoneinfo/zone.tab"

// systemTimezone returns a name such as "Europe/Berlin", or "" if unknown.
func systemTimezone() string {
	name := strings.TrimPrefix(os.Getenv("TZ"), ":")
	if name == "" {
		name, _ = os.Readlink("/etc/localtime")
	}
	if _, zone, found := strings.Cut(name, "zoneinfo/"); found {
		name = zone
	}
	return name
}

// firstWeatherLocation is the city shown until the user picks one: the main
// city of the system's time zone. China has one zone for the whole country, so
// it keeps the built-in city, as does a zone without a place, like UTC.
func firstWeatherLocation(timezone string) WeatherLocation {
	builtIn := defaultWeatherState().Location
	table, err := os.ReadFile(zoneTablePath)
	if err != nil || timezone == "" {
		return builtIn
	}
	for _, line := range strings.Split(string(table), "\n") {
		fields := strings.Split(line, "\t")
		if len(fields) < 3 || fields[2] != timezone || fields[0] == "CN" {
			continue
		}
		latitude, longitude, ok := parseZoneCoordinates(fields[1])
		if !ok {
			break
		}
		city := timezone[strings.LastIndex(timezone, "/")+1:]
		return WeatherLocation{
			ID:          "timezone:" + timezone,
			Name:        strings.ReplaceAll(city, "_", " "),
			CountryCode: fields[0],
			Latitude:    latitude,
			Longitude:   longitude,
			Timezone:    timezone,
		}
	}
	return builtIn
}

var zoneCoordinates = regexp.MustCompile(`^([+-])(\d\d)(\d\d)(\d\d)?([+-])(\d\d\d)(\d\d)(\d\d)?$`)

// parseZoneCoordinates reads ±DDMM±DDDMM and ±DDMMSS±DDDMMSS.
func parseZoneCoordinates(text string) (latitude, longitude float64, ok bool) {
	parts := zoneCoordinates.FindStringSubmatch(text)
	if parts == nil {
		return 0, 0, false
	}
	degrees := func(sign, degrees, minutes, seconds string) float64 {
		d, _ := strconv.ParseFloat(degrees, 64)
		m, _ := strconv.ParseFloat(minutes, 64)
		s, _ := strconv.ParseFloat("0"+seconds, 64)
		value := d + m/60 + s/3600
		if sign == "-" {
			return -value
		}
		return value
	}
	return degrees(parts[1], parts[2], parts[3], parts[4]),
		degrees(parts[5], parts[6], parts[7], parts[8]), true
}
