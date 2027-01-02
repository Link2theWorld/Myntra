package core

import "testing"

func TestDecodeShareLinksAnswersEveryLine(t *testing.T) {
	results := handleDecodeShareLinks(LinesParams{Lines: []string{
		"trojan://pw@a.example:443#one",
		"not a link",
		"socks5://b.example:1080#two",
	}})
	if len(results) != 3 || len(results[0]) != 1 || len(results[1]) != 0 || len(results[2]) != 1 {
		t.Fatalf("results = %v", results)
	}
	if results[0][0]["name"] != "one" || results[2][0]["name"] != "two" {
		t.Errorf("names = %v, %v", results[0][0]["name"], results[2][0]["name"])
	}
}
