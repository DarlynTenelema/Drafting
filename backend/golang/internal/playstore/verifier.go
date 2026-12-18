package playstore

import (
	"context"
	"fmt"
	"log/slog"
	"strings"
	"sync"
	"time"

	"backend/internal/config"

	"google.golang.org/api/androidpublisher/v3"
	"google.golang.org/api/option"
)

var (
	svcOnce sync.Once
	svcInst *androidpublisher.Service
	svcErr  error
)

// VerificationMode indica el modo de verificación de recibos de Google Play:
//   - "true" / "strict": valida contra Google Play Android Developer API y rechaza recibos inválidos.
//   - "audit": consulta Google Play y registra el resultado en logs sin bloquear compras (ideal para probar en producción antes de activar "true").
//   - "" / "false": desactivado (comportamiento legacy).
func VerificationMode() string {
	raw := strings.ToLower(strings.TrimSpace(config.GetEnv("GOOGLE_PLAY_VERIFICATION_ENABLED", "false")))
	switch raw {
	case "true", "strict", "1":
		return "strict"
	case "audit", "shadow", "log":
		return "audit"
	default:
		return "off"
	}
}

// PurchaseVerifier define el contrato para verificar recibos in-app y suscripciones.
type PurchaseVerifier interface {
	VerifyProductPurchase(ctx context.Context, packageName, productID, purchaseToken string) (string, error)
	VerifySubscriptionPurchase(ctx context.Context, packageName, subscriptionID, purchaseToken string) (string, error)
	VerifySubscriptionPurchaseDetails(ctx context.Context, packageName, subscriptionID, purchaseToken string) (SubscriptionVerification, error)
}

// Service implementa PurchaseVerifier usando Google Play Android Developer API.
type Service struct{}

// DefaultVerifier es la instancia por defecto reutilizada por los wrappers de paquete.
var DefaultVerifier PurchaseVerifier = &Service{}

func getService() (*androidpublisher.Service, error) {
	svcOnce.Do(func() {
		saJSON := strings.TrimSpace(config.GetEnv("GOOGLE_PLAY_SERVICE_ACCOUNT_JSON", ""))
		if saJSON == "" {
			svcErr = fmt.Errorf("GOOGLE_PLAY_SERVICE_ACCOUNT_JSON no configurado")
			return
		}
		// Usar context.Background() para que el token source OAuth2 no expire con el primer request.
		svcInst, svcErr = androidpublisher.NewService(
			context.Background(),
			option.WithCredentialsJSON([]byte(saJSON)),
			option.WithScopes(androidpublisher.AndroidpublisherScope),
		)
	})
	return svcInst, svcErr
}

// VerifyProductPurchase valida un producto consumible/in-app (packs, trivia, donaciones)
// contra Google Play Developer API. Devuelve el OrderId oficial de Google si está disponible.
func VerifyProductPurchase(ctx context.Context, packageName, productID, purchaseToken string) (string, error) {
	mode := VerificationMode()
	if mode == "off" {
		return "", nil
	}

	pkg := strings.TrimSpace(packageName)
	if pkg == "" {
		pkg = strings.TrimSpace(config.GetEnv("GOOGLE_PLAY_PACKAGE_NAME", "com.drafting.app"))
	}
	if strings.TrimSpace(purchaseToken) == "" {
		err := fmt.Errorf("purchase_token requerido para verificación con Google Play")
		if mode == "audit" {
			slog.Warn("[PlayVerify:AUDIT] Recibo sin purchase_token", "product_id", productID, "package", pkg)
			return "", nil
		}
		return "", err
	}

	verifyCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()

	svc, err := getService()
	if err != nil {
		if mode == "audit" {
			slog.Warn("[PlayVerify:AUDIT] No se pudo inicializar cliente AndroidPublisher", "error", err)
			return "", nil
		}
		return "", fmt.Errorf("error inicializando verificación de Google Play: %w", err)
	}

	purchase, err := svc.Purchases.Products.Get(pkg, productID, purchaseToken).Context(verifyCtx).Do()
	if err != nil {
		if mode == "audit" {
			slog.Warn("[PlayVerify:AUDIT] Error consultando producto en Google Play",
				"product_id", productID, "package", pkg, "error", err)
			return "", nil
		}
		return "", fmt.Errorf("no se pudo verificar la compra en Google Play")
	}

	// PurchaseState: 0 = Purchased, 1 = Canceled, 2 = Pending
	if purchase.PurchaseState != 0 {
		if mode == "audit" {
			slog.Warn("[PlayVerify:AUDIT] Estado de compra no completado",
				"product_id", productID, "state", purchase.PurchaseState, "order_id", purchase.OrderId)
			return purchase.OrderId, nil
		}
		return "", fmt.Errorf("la compra no se encuentra completada en Google Play (estado=%d)", purchase.PurchaseState)
	}

	slog.Info("[PlayVerify] Compra verificada con Google Play",
		"mode", mode, "product_id", productID, "order_id", purchase.OrderId)
	return purchase.OrderId, nil
}

// SubscriptionVerification contiene el OrderID y la fecha real de vencimiento devuelta por Google Play.
type SubscriptionVerification struct {
	OrderID    string
	ExpiryTime *time.Time
}

// VerifySubscriptionPurchase valida una suscripción contra Google Play Developer API.
func VerifySubscriptionPurchase(ctx context.Context, packageName, subscriptionID, purchaseToken string) (string, error) {
	res, err := VerifySubscriptionPurchaseDetails(ctx, packageName, subscriptionID, purchaseToken)
	if err != nil {
		return "", err
	}
	return res.OrderID, nil
}

// VerifySubscriptionPurchaseDetails valida una suscripción contra Google Play Developer API
// y retorna tanto el OrderID oficial como el ExpiryTime real del ciclo vigente.
func VerifySubscriptionPurchaseDetails(ctx context.Context, packageName, subscriptionID, purchaseToken string) (SubscriptionVerification, error) {
	mode := VerificationMode()
	if mode == "off" {
		return SubscriptionVerification{}, nil
	}

	pkg := strings.TrimSpace(packageName)
	if pkg == "" {
		pkg = strings.TrimSpace(config.GetEnv("GOOGLE_PLAY_PACKAGE_NAME", "com.drafting.app"))
	}
	if strings.TrimSpace(purchaseToken) == "" {
		err := fmt.Errorf("purchase_token requerido para verificación de suscripción con Google Play")
		if mode == "audit" {
			slog.Warn("[PlayVerify:AUDIT] Suscripción sin purchase_token", "subscription_id", subscriptionID, "package", pkg)
			return SubscriptionVerification{}, nil
		}
		return SubscriptionVerification{}, err
	}

	verifyCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()

	svc, err := getService()
	if err != nil {
		if mode == "audit" {
			slog.Warn("[PlayVerify:AUDIT] No se pudo inicializar cliente AndroidPublisher", "error", err)
			return SubscriptionVerification{}, nil
		}
		return SubscriptionVerification{}, fmt.Errorf("error inicializando verificación de Google Play: %w", err)
	}

	sub, err := svc.Purchases.Subscriptionsv2.Get(pkg, purchaseToken).Context(verifyCtx).Do()
	if err != nil {
		if mode == "audit" {
			slog.Warn("[PlayVerify:AUDIT] Error consultando suscripción en Google Play",
				"subscription_id", subscriptionID, "package", pkg, "error", err)
			return SubscriptionVerification{}, nil
		}
		return SubscriptionVerification{}, fmt.Errorf("no se pudo verificar la suscripción en Google Play")
	}

	result := SubscriptionVerification{}
	var matchedLineItem *androidpublisher.SubscriptionPurchaseLineItem
	for _, li := range sub.LineItems {
		if li == nil {
			continue
		}
		if strings.TrimSpace(subscriptionID) == "" || strings.EqualFold(strings.TrimSpace(li.ProductId), strings.TrimSpace(subscriptionID)) {
			matchedLineItem = li
			break
		}
	}
	if matchedLineItem == nil && len(sub.LineItems) > 0 && strings.TrimSpace(subscriptionID) != "" {
		if mode == "audit" {
			slog.Warn("[PlayVerify:AUDIT] ProductId de suscripción no coincide",
				"expected_subscription_id", subscriptionID, "actual_product_id", sub.LineItems[0].ProductId)
			matchedLineItem = sub.LineItems[0]
		} else {
			return SubscriptionVerification{}, fmt.Errorf("el recibo de suscripción no corresponde al plan solicitado (%s)", subscriptionID)
		}
	}
	if matchedLineItem != nil {
		result.OrderID = matchedLineItem.LatestSuccessfulOrderId
		if rawExp := strings.TrimSpace(matchedLineItem.ExpiryTime); rawExp != "" {
			if parsed, parseErr := time.Parse(time.RFC3339, rawExp); parseErr == nil {
				utc := parsed.UTC()
				result.ExpiryTime = &utc
			}
		}
	}

	activeStates := sub.SubscriptionState == "SUBSCRIPTION_STATE_ACTIVE" ||
		sub.SubscriptionState == "SUBSCRIPTION_STATE_IN_GRACE_PERIOD"
	if !activeStates {
		if mode == "audit" {
			slog.Warn("[PlayVerify:AUDIT] Suscripción no activa",
				"subscription_id", subscriptionID, "state", sub.SubscriptionState, "order_id", result.OrderID)
			return result, nil
		}
		return SubscriptionVerification{}, fmt.Errorf("la suscripción no se encuentra activa en Google Play (estado=%s)", sub.SubscriptionState)
	}

	slog.Info("[PlayVerify] Suscripción verificada con Google Play",
		"mode", mode, "subscription_id", subscriptionID, "state", sub.SubscriptionState, "order_id", result.OrderID)
	return result, nil
}

func (s *Service) VerifyProductPurchase(ctx context.Context, packageName, productID, purchaseToken string) (string, error) {
	return VerifyProductPurchase(ctx, packageName, productID, purchaseToken)
}

func (s *Service) VerifySubscriptionPurchase(ctx context.Context, packageName, subscriptionID, purchaseToken string) (string, error) {
	return VerifySubscriptionPurchase(ctx, packageName, subscriptionID, purchaseToken)
}

func (s *Service) VerifySubscriptionPurchaseDetails(ctx context.Context, packageName, subscriptionID, purchaseToken string) (SubscriptionVerification, error) {
	return VerifySubscriptionPurchaseDetails(ctx, packageName, subscriptionID, purchaseToken)
}
