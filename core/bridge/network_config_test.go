package main

import (
	"context"
	"encoding/hex"
	"fmt"
	"path/filepath"
	"strings"
	"testing"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
)

func staticConfig(payload string) int32 {
	return initializeNetworkWithRoutes([]byte(payload))
}

func openBridgeDatabase(t *testing.T) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "sentinel.db")
	if code := initialize(path); code != 0 {
		t.Fatalf("initialize: код %d", code)
	}
	t.Cleanup(func() { shutdown() })
	profile, err := database.LocalProfile(context.Background())
	if err != nil {
		t.Fatalf("локальный профиль: %v", err)
	}
	return hex.EncodeToString(profile.ID[:])
}

func routeEntry(destination, nextHop string, hopLimit int) string {
	return fmt.Sprintf(
		`{"destination": "%s", "nextHop": "%s", "hopLimit": %d}`,
		destination, nextHop, hopLimit)
}

func standConfig(localID, peerID, remoteID string) string {
	return fmt.Sprintf(
		`{"version": 1, "localNodeId": "%s", "routes": [%s]}`,
		localID, routeEntry(remoteID, peerID, 2))
}

func TestNetworkInitializeWithRoutesWithoutDatabase(t *testing.T) {
	if code := staticConfig(standConfig("ab"+strings.Repeat("11", 31), "cd"+strings.Repeat("22", 31), "ee"+strings.Repeat("33", 31))); code != -2 {
		t.Fatalf("статическая инициализация без базы: код %d", code)
	}
	// Пустой payload — неверный аргумент ещё до проверки состояния.
	if code := staticConfig(""); code != -1 {
		t.Fatalf("пустой payload без базы: код %d", code)
	}
}

func TestNetworkInitializeWithRoutesAcceptsStandTable(t *testing.T) {
	// Одна база на весь тест: каждое переоткрытие сохраняет идентичность.
	path := filepath.Join(t.TempDir(), "sentinel.db")
	if code := initialize(path); code != 0 {
		t.Fatalf("initialize: код %d", code)
	}
	t.Cleanup(func() { shutdown() })
	profile, err := database.LocalProfile(context.Background())
	if err != nil {
		t.Fatalf("локальный профиль: %v", err)
	}
	localID := hex.EncodeToString(profile.ID[:])
	peerID := "bb" + strings.Repeat("22", 31)
	remoteID := "cc" + strings.Repeat("33", 31)

	if code := staticConfig(standConfig(localID, peerID, remoteID)); code != 0 {
		t.Fatalf("статическая инициализация: код %d", code)
	}
	if network == nil || link == nil {
		t.Fatal("статический Engine не опубликован")
	}
	// Обычная инициализация после статической остаётся идемпотентной и не
	// заменяет маршрутизированный Engine.
	if code := int(NetworkInitialize()); code != 0 {
		t.Fatalf("прямая инициализация после статической: код %d", code)
	}
	if len(network.Neighbors()) != 0 {
		t.Fatal("Engine запущен без вызова Start")
	}

	if code := shutdown(); code != 0 {
		t.Fatalf("shutdown: код %d", code)
	}

	// Границы бюджета хопов: принимаются и 1, и максимум протокола; парсер
	// принимает hex-символы любого регистра.
	if code := initialize(path); code != 0 {
		t.Fatalf("повторное открытие: код %d", code)
	}
	bounded := fmt.Sprintf(
		`{"version": 1, "localNodeId": "%s", "routes": [%s, %s]}`,
		strings.ToUpper(localID),
		routeEntry(remoteID, peerID, 1),
		routeEntry(strings.ToUpper(peerID), strings.ToUpper(remoteID), int(protocol.MaxHopLimit)))
	if code := staticConfig(bounded); code != 0 {
		t.Fatalf("граничные hopLimit: код %d", code)
	}

	if code := shutdown(); code != 0 {
		t.Fatalf("shutdown: код %d", code)
	}

	// Граница размера: таблица, дополненная ровно до 16384 байт, проходит.
	if code := initialize(path); code != 0 {
		t.Fatalf("повторное открытие: код %d", code)
	}
	full := standConfig(localID, peerID, remoteID)
	padded := full + strings.Repeat(" ", networkConfigMaxBytes-len(full))
	if code := staticConfig(padded); code != 0 {
		t.Fatalf("таблица с дополнением до границы: код %d", code)
	}
}

func TestNetworkInitializeWithRoutesRejectsInvalidConfigurations(t *testing.T) {
	localID := openBridgeDatabase(t)
	peerID := "bb" + strings.Repeat("22", 31)
	remoteID := "cc" + strings.Repeat("33", 31)
	valid := standConfig(localID, peerID, remoteID)

	tooManyRoutes := make([]string, 0, networkConfigMaxRoutes+1)
	for i := 0; i <= networkConfigMaxRoutes; i++ {
		tooManyRoutes = append(tooManyRoutes,
			routeEntry(fmt.Sprintf("%064x", i+1), peerID, 1))
	}
	oversized := valid + strings.Repeat(" ", networkConfigMaxBytes+1)

	cases := map[string]string{
		"сломанный json":               `{"version": 1,`,
		"неизвестное поле":             fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "extra": true, "routes": [%s]}`, localID, routeEntry(remoteID, peerID, 2)),
		"данные после объекта":         valid + ` {}`,
		"мусор после объекта":          valid + ` x`,
		"версия ноль":                  fmt.Sprintf(`{"version": 0, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(remoteID, peerID, 2)),
		"версия отсутствует":           fmt.Sprintf(`{"localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(remoteID, peerID, 2)),
		"localNodeId отсутствует":      fmt.Sprintf(`{"version": 1, "routes": [%s]}`, routeEntry(remoteID, peerID, 2)),
		"routes отсутствуют":           fmt.Sprintf(`{"version": 1, "localNodeId": "%s"}`, localID),
		"routes пусты":                 fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": []}`, localID),
		"localNodeId короткий":         standConfig("ab", peerID, remoteID),
		"localNodeId не hex":           standConfig(strings.Repeat("zz", 32), peerID, remoteID),
		"localNodeId нулевой":          standConfig(strings.Repeat("00", 32), peerID, remoteID),
		"destination некорректный":     fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry("cc", peerID, 2)),
		"nextHop нулевой":              fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(remoteID, strings.Repeat("00", 32), 2)),
		"hopLimit ноль":                fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(remoteID, peerID, 0)),
		"hopLimit больше максимума":    fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(remoteID, peerID, int(protocol.MaxHopLimit)+1)),
		"hopLimit отсутствует":         fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [{"destination": "%s", "nextHop": "%s"}]}`, localID, remoteID, peerID),
		"hopLimit дробный":             fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [{"destination": "%s", "nextHop": "%s", "hopLimit": 2.5}]}`, localID, remoteID, peerID),
		"hopLimit отрицательный":       fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [{"destination": "%s", "nextHop": "%s", "hopLimit": -1}]}`, localID, remoteID, peerID),
		"hopLimit строкой":             fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [{"destination": "%s", "nextHop": "%s", "hopLimit": "2"}]}`, localID, remoteID, peerID),
		"поля маршрута отсутствуют":    fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [{"destination": "%s", "hopLimit": 2}]}`, localID, remoteID),
		"повтор destination":           fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s, %s]}`, localID, routeEntry(remoteID, peerID, 2), routeEntry(remoteID, peerID, 1)),
		"destination равен локальному": fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(localID, peerID, 1)),
		"nextHop равен локальному":     fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(remoteID, localID, 2)),
		"localNodeId не совпадает":     standConfig(strings.Repeat("dd", 32), peerID, remoteID),
		"слишком много routes":         fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, strings.Join(tooManyRoutes, ", ")),
		"превышен размер payload":      oversized,
	}

	for name, payload := range cases {
		if code := staticConfig(payload); code != -1 {
			t.Fatalf("%s: код %d, ожидался -1", name, code)
		}
		if network != nil {
			t.Fatalf("%s: частичная инициализация оставила Engine", name)
		}
	}

	// Отклонённая конфигурация не оставляет состояния: прямой Engine создаётся
	// после отказа, а повторная статическая попытка — ошибка состояния.
	if code := int(NetworkInitialize()); code != 0 {
		t.Fatalf("прямая инициализация после отказов: код %d", code)
	}
	if code := staticConfig(valid); code != -3 {
		t.Fatalf("статическая инициализация при существующем Engine: код %d", code)
	}
	// Прямой Engine не затронут отклонённой статической попыткой.
	if code := int(NetworkInitialize()); code != 0 {
		t.Fatalf("повтор прямой инициализации: код %d", code)
	}
	if len(network.Neighbors()) != 0 {
		t.Fatal("отклонённая статическая попытка заменила Engine")
	}
}
