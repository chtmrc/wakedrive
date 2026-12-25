import Foundation
#if os(iOS)
import UIKit
import CarPlay
import MapKit

/// Delegato ufficiale della schermata CarPlay sul cruscotto dell'automobile
class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    
    private var interfaceController: CPInterfaceController?
    
    // MARK: - Connessione automatica all'accensione dell'auto
    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, 
                                  didConnect interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController
        print("🚗 CarPlay agganciato dal cruscotto dell'auto!")
        
        // 1. Mostra la dashboard ufficiale sul display touch da 10 pollici dell'auto
        showCarPlayDashboard(interfaceController: interfaceController)
        
        // 2. Sveglia istantaneamente l'Apple Watch al polso!
        CarPlayAndAudioCoordinator.shared.onCarPlayDidConnect()
        
        // 3. Ascolta gli allarmi del Watch per mostrare il banner sul cruscotto
        setupAlertListener()
    }
    
    // MARK: - Disconnessione quando spegni l'auto
    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, 
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        print("🚗 Auto spenta / CarPlay disconnesso: disattivo sensori")
        self.interfaceController = nil
        CarPlayAndAudioCoordinator.shared.onCarPlayDidDisconnect()
    }
    
    // MARK: - Schermata Cruscotto Auto
    private func showCarPlayDashboard(interfaceController: CPInterfaceController) {
        let statusItem = CPInformationItem(title: "Stato", detail: "Protezione attiva al polso")
        let heartItem = CPInformationItem(title: "Sensori", detail: "Monitoraggio continuo micro-sonni")
        let audioItem = CPInformationItem(title: "Audio", detail: "Altoparlanti auto armati")
        
        let template = CPInformationTemplate(
            title: "WakeDrive Sicurezza",
            layout: .leading,
            items: [statusItem, heartItem, audioItem],
            actions: [
                CPTextButton(title: "Test Allarme", textStyle: .cancel) { [weak self] (_: CPTextButton) in
                    self?.showDrowsinessAlertOnDashboard(restArea: "Autogrill Cantagallo", distance: 1.8)
                }
            ]
        )
        
        interfaceController.setRootTemplate(template, animated: true, completion: nil)
    }
    
    // MARK: - Alert visivo e navigatore sosta sul cruscotto
    private func setupAlertListener() {
        WatchConnectivityManager.shared.onDrowsinessAlertReceived = { [weak self] restArea, distance in
            Task { @MainActor in
                self?.showDrowsinessAlertOnDashboard(restArea: restArea, distance: distance ?? 0)
            }
        }
    }
    
    func showDrowsinessAlertOnDashboard(restArea: String, distance: Double) {
        guard let controller = interfaceController else { return }
        
        let navigateAction = CPAlertAction(title: "Portami all'Area Sosta", style: .default) { _ in
            // Apre la navigazione di Apple Maps direttamente su CarPlay!
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = restArea
            let search = MKLocalSearch(request: request)
            search.start { response, _ in
                if let mapItem = response?.mapItems.first {
                    mapItem.openInMaps(launchOptions: [
                        MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving
                    ])
                }
            }
        }
        
        let dismissAction = CPAlertAction(title: "Sto Bene", style: .cancel) { [weak self] _ in
            self?.interfaceController?.dismissTemplate(animated: true, completion: nil)
            CarPlayAndAudioCoordinator.shared.stopLoudCarAlarm()
        }
        
        let distanceText = distance > 0 ? " a circa \(String(format: "%.1f", distance)) km" : ""
        let alert = CPActionSheetTemplate(
            title: "ATTENZIONE: CALO DI ATTENZIONE",
            message: "Fermati appena puoi in un luogo sicuro.\n\(restArea)\(distanceText)",
            actions: [navigateAction, dismissAction]
        )
        
        controller.presentTemplate(alert, animated: true, completion: nil)
        
        // Suona anche le casse
        CarPlayAndAudioCoordinator.shared.triggerLoudCarAlarm(restArea: restArea, distance: distance > 0 ? distance : nil)
    }
}
#endif
