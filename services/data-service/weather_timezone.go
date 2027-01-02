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
	name, set := os.LookupEnv("TZ")
	if !set {
		name, _ = os.Readlink("/etc/localtime")
	}
	if _, zone, found := strings.Cut(name, "zoneinfo/"); found {
		name = zone
	}
	return strings.TrimPrefix(name, ":")
}

// Use a representative city only when no weather preferences were saved.
// A persisted empty list means the user removed the last city.
func initializeWeatherState(state *WeatherState) {
	if state.SchemaVersion == 0 && state.Locations == nil && state.Location.ID == "" && !validWeatherLocation(state.Location) {
		*state = WeatherState{Location: firstWeatherLocation(systemTimezone()), Units: state.Units}
	}
	normalizeWeatherState(state)
}

// Keep the existing default for Chinese zones and zones without a place.
func firstWeatherLocation(timezone string) WeatherLocation {
	builtIn := defaultWeatherState().Location
	if !strings.Contains(timezone, "/") {
		return builtIn
	}
	table, err := os.ReadFile(zoneTablePath)
	if err != nil {
		return builtIn
	}
	for _, line := range strings.Split(string(table), "\n") {
		fields := strings.Split(line, "\t")
		if len(fields) < 3 || len(fields[0]) != 2 || fields[2] != timezone || fields[0] == "CN" {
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

var zoneCoordinates = regexp.MustCompile(`^([+-])(\d\d)([0-5]\d)([0-5]\d)?([+-])(\d\d\d)([0-5]\d)([0-5]\d)?$`)

// parseZoneCoordinates reads ±DDMM±DDDMM and ±DDMMSS±DDDMMSS.
func parseZoneCoordinates(text string) (latitude, longitude float64, ok bool) {
	parts := zoneCoordinates.FindStringSubmatch(text)
	if parts == nil || len(parts[4]) != len(parts[8]) {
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
	latitude = degrees(parts[1], parts[2], parts[3], parts[4])
	longitude = degrees(parts[5], parts[6], parts[7], parts[8])
	return latitude, longitude, latitude >= -90 && latitude <= 90 && longitude >= -180 && longitude <= 180
}
