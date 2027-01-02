package core

import "github.com/metacubex/mihomo/common/convert"

func handleDecodeShareLinks(params LinesParams) [][]map[string]any {
	results := make([][]map[string]any, len(params.Lines))
	for i, line := range params.Lines {
		proxies, err := convert.ConvertsV2Ray([]byte(line))
		if err != nil {
			proxies = []map[string]any{}
		}
		results[i] = proxies
	}
	return results
}
