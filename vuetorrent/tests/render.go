// Render only with fixture parameters in the package smoke test.
package main

import (
	"crypto/sha256"
	"encoding/base64"
	"fmt"
	"os"
	"text/template"
)

func main() {
	funcs := template.FuncMap{
		"default": func(fallback, value string) string {
			if value == "" {
				return fallback
			}
			return value
		},
		"b64enc": func(value string) string {
			return base64.StdEncoding.EncodeToString([]byte(value))
		},
		"stable_secret": func(seed string) string { return "fixture-only:" + seed },
		"sha256sum":     func(value string) string { return fmt.Sprintf("%x", sha256.Sum256([]byte(value))) },
	}
	t, err := template.New("manifest").Funcs(funcs).Parse(string(mustRead(os.Args[1])))
	if err != nil {
		panic(err)
	}
	data := map[string]map[string]string{
		"S": {"AppDomain": os.Args[2], "DeployID": "fixture-" + os.Args[2]},
		"U": {"WebUIPassword": os.Getenv("FIXTURE_PASSWORD"), "BTPort": os.Args[3], "GithubAuth": ""},
	}
	if err := t.Execute(os.Stdout, data); err != nil {
		panic(err)
	}
}

func mustRead(name string) []byte {
	b, err := os.ReadFile(name)
	if err != nil {
		panic(err)
	}
	return b
}
