package main

import (
	"math"
	"os"
	"testing"
)

func TestFirstWeatherLocation(t *testing.T) {
	if _, err := os.Stat(zoneTablePath); err != nil {
		t.Skip("no time zone table on this system")
	}
	builtIn := defaultWeatherState().Location
	for _, test := range []struct {
		timezone, name, country string
		latitude, longitude     float64
	}{
		{"Europe/Berlin", "Berlin", "DE", 52.5, 13.37},
		{"America/Sao_Paulo", "Sao Paulo", "BR", -23.53, -46.62},
		{"America/Argentina/Buenos_Aires", "Buenos Aires", "AR", -34.6, -58.45},
		{"America/New_York", "New York", "US", 40.71, -74.01},
		{"Asia/Shanghai", builtIn.Name, "CN", builtIn.Latitude, builtIn.Longitude},
		{"UTC", builtIn.Name, "CN", builtIn.Latitude, builtIn.Longitude},
		{"", builtIn.Name, "CN", builtIn.Latitude, builtIn.Longitude},
	} {
		location, err := normalizeWeatherLocation(firstWeatherLocation(test.timezone))
		if err != nil || location.Name != test.name || location.CountryCode != test.country ||
			math.Abs(location.Latitude-test.latitude) > 0.02 ||
			math.Abs(location.Longitude-test.longitude) > 0.02 {
			t.Errorf("%q: %+v %v", test.timezone, location, err)
		}
	}
}

func TestZoneCoordinates(t *testing.T) {
	latitude, longitude, ok := parseZoneCoordinates("-0312-06001")
	if !ok || latitude != -3.2 || math.Abs(longitude+60.0167) > 0.001 {
		t.Errorf("minutes: %v %v %v", latitude, longitude, ok)
	}
	latitude, longitude, ok = parseZoneCoordinates("+404251-0740023")
	if !ok || math.Abs(latitude-40.7142) > 0.001 || math.Abs(longitude+74.0064) > 0.001 {
		t.Errorf("seconds: %v %v %v", latitude, longitude, ok)
	}
	for _, text := range []string{"", "+5230", "5230+01322", "+52301+01322"} {
		if _, _, ok := parseZoneCoordinates(text); ok {
			t.Errorf("%q was accepted", text)
		}
	}
}

func TestWeatherStartsInTheSystemTimezone(t *testing.T) {
	t.Setenv("TZ", "Europe/Berlin")
	var fresh WeatherState
	normalizeWeatherState(&fresh)
	if fresh.Location.Name != "Berlin" || len(fresh.Locations) != 1 || fresh.Locations[0].ID != fresh.Location.ID {
		t.Errorf("first start: %+v", fresh)
	}
	// A saved city stays, whatever the time zone.
	saved := defaultWeatherState()
	normalizeWeatherState(&saved)
	if saved.Location.ID != "legacy:changsha" || len(saved.Locations) != 1 {
		t.Errorf("saved city: %+v", saved)
	}
}
