import Flutter
import GoogleMaps
import MapKit
import FirebaseCore
import CoreLocation
import UIKit
import Darwin
import AVFoundation
import AudioToolbox
import StoreKit
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var relayDiscovery: OrbitRelayDiscovery?
  private var billing: OrbitStoreBilling?
  private var mapsKeyConfigured=false
  private var mapsKeyAttempted=false
  // Ensure key registration precedes map plugin registration on the scene path.
  private func configureMapsIfNeeded() {
    guard !mapsKeyAttempted else { return }
    mapsKeyAttempted=true
    // Key is injected from ignored ios/Flutter/GoogleMapsSecrets.xcconfig.
    if let key = Bundle.main.object(forInfoDictionaryKey: "OrbitGoogleMapsApiKey")
        as? String,
       !key.isEmpty, !key.contains("$("),
       key != "NO_GOOGLE_MAPS_IOS_KEY_CONFIGURED" {
      mapsKeyConfigured=GMSServices.provideAPIKey(key)
      #if DEBUG
      NSLog("Orbit Maps SDK local key registration: %@", mapsKeyConfigured ? "accepted" : "rejected")
      #endif
    }
  }
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Initialize only the verified Orbit Firebase project; never create a
    // second default app or accept a plist for another bundle/project.
    if FirebaseApp.app() == nil,
       let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
       let options = FirebaseOptions(contentsOfFile: path),
       options.bundleID == Bundle.main.bundleIdentifier,
       options.projectID == "orbit-app-4cb36" {
      FirebaseApp.configure(options: options)
    }
    configureMapsIfNeeded()
    WorkmanagerPlugin.registerLaunchHandlers()
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    configureMapsIfNeeded()
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "OrbitRelayDiscovery") {
      relayDiscovery = OrbitRelayDiscovery(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "OrbitStoreBilling") {
      billing = OrbitStoreBilling(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "OrbitMapProvider") {
      let channel=FlutterMethodChannel(name:"orbit/map_provider",binaryMessenger:registrar.messenger())
      channel.setMethodCallHandler { [weak self] call,result in
        if call.method == "configured" { result(self?.mapsKeyConfigured ?? false) }
        else { result(FlutterMethodNotImplemented) }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "OrbitLocationLabel") {
      let channel=FlutterMethodChannel(name:"orbit/location_label",binaryMessenger:registrar.messenger())
      channel.setMethodCallHandler { call,result in
        guard call.method=="locality" else {result(FlutterMethodNotImplemented);return}
        guard let args=call.arguments as? [String:Any],
              let lat=args["latitude"] as? Double,let lng=args["longitude"] as? Double,
              lat.isFinite,lng.isFinite,(-90.0...90.0).contains(lat),(-180.0...180.0).contains(lng) else {result(nil);return}
        let geocoder=CLGeocoder()
        // Locality only: no street, postcode, house number or coordinates in the label.
        geocoder.reverseGeocodeLocation(CLLocation(latitude:lat,longitude:lng)) { [geocoder] places,error in
          _ = geocoder
          let place=places?.first
          let label=error == nil ? (place?.locality ?? place?.administrativeArea ?? place?.country) : nil
          DispatchQueue.main.async {result(label)}
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "OrbitPlaces") {
      let channel=FlutterMethodChannel(name:"orbit/places",binaryMessenger:registrar.messenger())
      channel.setMethodCallHandler { [weak self] call,result in
        guard call.method=="autocomplete" else {result(FlutterMethodNotImplemented);return}
        guard let args=call.arguments as? [String:Any],
              let raw=args["input"] as? String else {
          result(FlutterError(code:"invalid",message:"Invalid place query",details:nil));return
        }
        let query=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (3...160).contains(query.count) else {
          result(FlutterError(code:"invalid",message:"Invalid place query",details:nil));return
        }
        guard self?.mapsKeyConfigured==true,
              let key=Bundle.main.object(forInfoDictionaryKey:"OrbitGoogleMapsApiKey") as? String,
              let bundle=Bundle.main.bundleIdentifier else {
          OrbitApplePlaceSuggestions.start(query,result:result);return
        }
        guard let url=URL(string:"https://places.googleapis.com/v1/places:autocomplete"),
              let payload=try? JSONSerialization.data(withJSONObject:["input":query]) else {
          result(FlutterError(code:"invalid",message:"Invalid place query",details:nil));return
        }
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:5)
        request.httpMethod="POST"
        request.httpBody=payload
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue(key,forHTTPHeaderField:"X-Goog-Api-Key")
        request.setValue(bundle,forHTTPHeaderField:"X-Ios-Bundle-Identifier")
        request.setValue("suggestions.placePrediction.text.text",forHTTPHeaderField:"X-Goog-FieldMask")
        URLSession.shared.dataTask(with:request) { data,response,error in
          DispatchQueue.main.async {
            let status=(response as? HTTPURLResponse)?.statusCode ?? 0
            guard error==nil,status==200,let data=data,
                  let json=String(data:data,encoding:.utf8) else {
              #if DEBUG
              NSLog("Orbit Places Google HTTP status: %d; using Apple Maps fallback",status)
              #endif
              OrbitApplePlaceSuggestions.start(query,result:result);return
            }
            result(json)
          }
        }.resume()
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "OrbitCaptureInspection") {
      let channel = FlutterMethodChannel(name: "orbit/capture_inspection", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "inspect" || call.method == "sanitizeMp4" else { result(FlutterMethodNotImplemented); return }
        guard let args = call.arguments as? [String:Any], let path = args["path"] as? String else {
          result(FlutterError(code: "invalid", message: "Capture unavailable", details: nil)); return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          if call.method == "sanitizeMp4" {
            guard let output = args["output"] as? String else {
              DispatchQueue.main.async { result(FlutterError(code:"invalid",message:"Export unavailable",details:nil)) }
              return
            }
            sanitizeOrbitMp4(path,output,muted:args["muted"] as? Bool ?? false) { success in
              DispatchQueue.main.async {
                if success { result(nil) }
                else { result(FlutterError(code:"invalid",message:"MP4 export unavailable",details:nil)) }
              }
            }
            return
          }
          let metadata = inspectOrbitCapture(path)
          DispatchQueue.main.async {
            if let metadata = metadata { result(metadata) }
            else { result(FlutterError(code: "invalid", message: "Capture metadata unavailable", details: nil)) }
          }
        }
      }
    }
  }
}


// Foreground-only Bonjour. Random service name and TCP port only.
private final class OrbitRelayDiscovery: NSObject, NetServiceDelegate, NetServiceBrowserDelegate {
  private var channel: FlutterMethodChannel
  private var published: NetService?
  private var browser: NetServiceBrowser?
  private var resolving: [String: NetService] = [:]
  private var peers: [String: [String: Any]] = [:]
  private var ownName = ""
  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "orbit/relay_discovery", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(FlutterError(code: "unavailable", message: nil, details: nil)); return }
      switch call.method {
      case "start":
        guard let args = call.arguments as? [String: Any],
              let name = args["name"] as? String,
              name.range(of: "^o-[a-f0-9]{24}$", options: .regularExpression) != nil,
              let port = args["port"] as? Int, (1024...65535).contains(port) else {
          result(FlutterError(code: "invalid", message: "Invalid Relay service", details: nil)); return
        }
        self.start(name: name, port: port); result(nil)
      case "peers": result(Array(self.peers.values.prefix(24)))
      case "stop": self.stop(); result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    NotificationCenter.default.addObserver(self, selector: #selector(didBackground(_:)), name: UIApplication.didEnterBackgroundNotification, object: nil)
  }
  deinit { NotificationCenter.default.removeObserver(self); stop(); channel.setMethodCallHandler(nil) }
  private func start(name: String, port: Int) {
    stop()
    ownName = name
    let service = NetService(domain: "local.", type: "_orbitrelay._tcp.", name: name, port: Int32(port))
    service.delegate = self; published = service; service.publish()
    let scan = NetServiceBrowser()
    scan.delegate = self; browser = scan
    scan.searchForServices(ofType: "_orbitrelay._tcp.", inDomain: "local.")
  }
  @objc private func didBackground(_ notification: Notification) { stop() }
  private func stop() {
    published?.stop(); published = nil
    browser?.stop(); browser = nil
    for service in resolving.values { service.stop() }
    resolving.removeAll(); peers.removeAll(); ownName = ""
  }
  func netServiceDidPublish(_ sender: NetService) { if sender === published { ownName = sender.name } }
  func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) { if sender === published { stop() } }
  func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    guard browser === self.browser, service.name != ownName, service.name.hasPrefix("o-"),
          resolving.count < 24, resolving[service.name] == nil else { return }
    resolving[service.name] = service; service.delegate = self; service.resolve(withTimeout: 4)
  }
  func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
    guard browser === self.browser else { return }
    resolving.removeValue(forKey: service.name)?.stop(); peers.removeValue(forKey: service.name)
  }
  func netServiceDidResolveAddress(_ sender: NetService) {
    guard resolving[sender.name] === sender, sender.name != ownName, sender.port > 0 else { return }
    for address in sender.addresses ?? [] {
      let host: String? = address.withUnsafeBytes { raw in
        guard let ptr = raw.baseAddress?.assumingMemoryBound(to: sockaddr.self),
              address.count >= MemoryLayout<sockaddr>.size else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let bufferSize = socklen_t(buffer.count)
        let code = getnameinfo(ptr, socklen_t(address.count), &buffer, bufferSize, nil, 0, NI_NUMERICHOST)
        return code == 0 ? String(cString: buffer) : nil
      }
      if let host = host, !host.contains(":") {
        peers[sender.name] = ["host": host, "port": sender.port]; break
      }
    }
    resolving.removeValue(forKey: sender.name)
  }
  func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) { resolving.removeValue(forKey: sender.name) }
}

// AVMutableComposition copies only video/audio media tracks. No original
// location, timed metadata, or other source metadata is exported.
/// One short-lived autocomplete request, no GPS, no persisted query or result.
private final class OrbitApplePlaceSuggestions: NSObject, MKLocalSearchCompleterDelegate {
  private let completer=MKLocalSearchCompleter()
  private var callback: FlutterResult?

  static func start(_ query:String,result:@escaping FlutterResult) {
    let request=OrbitApplePlaceSuggestions()
    request.callback=result
    request.completer.delegate=request
    request.completer.resultTypes=[.address,.pointOfInterest]
    // Retain this delegate until completion or the bounded deadline.
    DispatchQueue.main.asyncAfter(deadline:.now()+5) {
      request.finish(nil)
    }
    request.completer.queryFragment=query
  }

  func completerDidUpdateResults(_ completer:MKLocalSearchCompleter) {
    let labels=completer.results.prefix(5).map { item in
      [item.title,item.subtitle].filter{ !$0.isEmpty }.joined(separator:", ")
    }
    finish(labels)
  }

  func completer(_ completer:MKLocalSearchCompleter,didFailWithError error:Error) {
    finish(nil)
  }

  private func finish(_ labels:[String]?) {
    guard let result=callback else {return}
    callback=nil
    completer.delegate=nil
    completer.cancel()
    guard let labels=labels,
          let data=try? JSONSerialization.data(withJSONObject:[
            "provider":"apple",
            "suggestions":labels.map { ["placePrediction":["text":["text":$0]]] }
          ]),
          let json=String(data:data,encoding:.utf8) else {
      result(FlutterError(code:"places_unavailable",message:"Place suggestions unavailable",details:nil));return
    }
    result(json)
  }
}

private func sanitizeOrbitMp4(_ path:String,_ output:String,muted:Bool,completion:@escaping (Bool)->Void) {
  let source=URL(fileURLWithPath:path).resolvingSymlinksInPath()
  let destination=URL(fileURLWithPath:output).resolvingSymlinksInPath()
  let cache=URL(fileURLWithPath:NSHomeDirectory()+"/Library/Caches").resolvingSymlinksInPath()
  let root=cache.appendingPathComponent("orbit-m23-capture-scratch").path
  let sourceRoots=[NSTemporaryDirectory(),cache.path,NSHomeDirectory()+"/Library/Application Support"]
    .map { URL(fileURLWithPath:$0).resolvingSymlinksInPath().path }
  guard sourceRoots.contains(where:{ source.path.hasPrefix($0.hasSuffix("/") ? $0 : $0+"/") }),
        destination.deletingLastPathComponent().path==root,
        destination.pathExtension=="mp4",source != destination,
        !FileManager.default.fileExists(atPath:destination.path),
        let size=try? source.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=524288000 else{
    completion(false);return
  }
  let asset=AVURLAsset(url:source)
  let composition=AVMutableComposition()
  let videos=asset.tracks(withMediaType:.video)
  let audio=muted ? [] : asset.tracks(withMediaType:.audio)
  guard videos.count==1,audio.count<=1 else{completion(false);return}
  do{
    for track in videos+audio {
      guard let target=composition.addMutableTrack(withMediaType:track.mediaType,preferredTrackID:kCMPersistentTrackID_Invalid) else {
        completion(false);return
      }
      try target.insertTimeRange(track.timeRange,of:track,at:track.timeRange.start)
      if track.mediaType == .video { target.preferredTransform=track.preferredTransform }
    }
  }catch{completion(false);return}
  guard let export=AVAssetExportSession(asset:composition,presetName:AVAssetExportPresetPassthrough),
        export.supportedFileTypes.contains(.mp4) else{completion(false);return}
  export.outputURL=destination;export.outputFileType = .mp4
  export.metadata=[];export.shouldOptimizeForNetworkUse=true
  export.exportAsynchronously {
    let success=export.status == .completed
    if !success { try? FileManager.default.removeItem(at:destination) }
    completion(success)
  }
}

private func inspectOrbitCapture(_ path: String) -> [String:Any]? {
  let url = URL(fileURLWithPath:path).resolvingSymlinksInPath()
  let roots = [NSTemporaryDirectory(),NSHomeDirectory()+"/Library/Caches",NSHomeDirectory()+"/Library/Application Support",NSHomeDirectory()+"/Documents"]
    .map { URL(fileURLWithPath:$0).resolvingSymlinksInPath().path }
  guard roots.contains(where:{ url.path.hasPrefix($0.hasSuffix("/") ? $0 : $0+"/") }),
        let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
        size > 0, size <= 524288000 else { return nil }
  let asset = AVURLAsset(url:url)
  let seconds = CMTimeGetSeconds(asset.duration)
  guard seconds.isFinite, seconds > 0, seconds <= 60 else { return nil }
  let audio = asset.tracks(withMediaType:.audio)
  let video = asset.tracks(withMediaType:.video)
  let metadata = asset.commonMetadata + asset.metadata + asset.availableMetadataFormats.flatMap { asset.metadata(forFormat:$0) }
  let hasLocation = metadata.contains { item in
    let key = ((item.identifier?.rawValue ?? "")+" "+(item.commonKey?.rawValue ?? "")+" "+String(describing:item.key)).lowercased()
    return key.contains("location") || key.contains("iso6709") || key.contains("gps")
  }
  var out:[String:Any] = ["duration_ms":Int((seconds*1000).rounded(.up)),
    "location_metadata":hasLocation,"audio_tracks":audio.count,"video_tracks":video.count]
  if let track=audio.first, let raw=track.formatDescriptions.first {
    let desc = raw as! CMAudioFormatDescription
    if let asbd=CMAudioFormatDescriptionGetStreamBasicDescription(desc) {
      out["audio_aac_lc"] = asbd.pointee.mFormatID == kAudioFormatMPEG4AAC
      out["audio_channels"] = Int(asbd.pointee.mChannelsPerFrame)
      out["audio_bps"] = Double(track.estimatedDataRate)
    }
  }
  if let track=video.first, let raw=track.formatDescriptions.first {
    let desc=raw as! CMVideoFormatDescription
    let dimensions=CMVideoFormatDescriptionGetDimensions(desc)
    out["video_h264"] = CMFormatDescriptionGetMediaSubType(desc) == kCMVideoCodecType_H264
    out["width"]=Int(dimensions.width);out["height"]=Int(dimensions.height)
    out["rotation_degrees"] = abs(track.preferredTransform.b)>abs(track.preferredTransform.a) ? 90 : 0
    out["fps"]=Double(track.nominalFrameRate);out["video_bps"]=Double(track.estimatedDataRate)
  }
  return out
}


// StoreKit2 returns signed JWS to Laravel. No local entitlement or receipt
// persistence. Unfinished transactions remain recoverable across restarts.
@available(iOS 15.0, *)
private final class OrbitStoreBilling {
  private let channel: FlutterMethodChannel
  private var busy = false
  private var verifiedForFinish:[String:StoreKit.Transaction]=[:]
  private var updatesTask:Task<Void,Never>?
  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name:"orbit/billing",binaryMessenger:messenger)
    #if DEBUG
    updatesTask=Task { [weak self] in
      for await _ in StoreKit.Transaction.updates {
        // No acknowledgement or entitlement before backend verification.
        await MainActor.run { self?.channel.invokeMethod("changed",arguments:nil) }
      }
    }
    #endif
    channel.setMethodCallHandler { [weak self] call,result in
      #if DEBUG
      guard let self = self else { result(FlutterError(code:"unavailable",message:"Store unavailable",details:nil)); return }
      Task { @MainActor in await self.handle(call,result) }
      #else
      result(FlutterError(code:"disabled",message:"Sandbox billing disabled",details:nil))
      #endif
    }
  }
  @MainActor private func handle(_ call:FlutterMethodCall,_ result:@escaping FlutterResult) async {
    guard !busy else {result(FlutterError(code:"busy",message:"Store busy",details:nil));return}
    busy=true;defer{busy=false}
    let args=call.arguments as? [String:Any] ?? [:]
    do {
      switch call.method {
      case "products":
        let mappings=args["mappings"] as? [[String:Any]] ?? []
        guard mappings.count<=16 else {throw BillingError.invalid}
        let ids=mappings.compactMap{$0["product_id"] as? String}
        let products=try await Product.products(for:ids)
        let rows:[[String:Any]]=mappings.compactMap { mapping in
          guard let id=mapping["product_id"] as? String, let product=products.first(where:{$0.id==id}),self.monthly(product) else{return nil}
          return ["id":mapping["id"] ?? NSNull(),"product_id":id,"base_plan_id":NSNull(),"price":product.displayPrice]
        }
        result(rows)
      case "purchase":
        guard #available(iOS 16.0, *) else {throw BillingError.invalid}
        let appVerification=try await AppTransaction.shared
        guard case .verified(let appTx)=appVerification,appTx.environment == .sandbox else {throw BillingError.invalid}
        guard args["environment"] as? String=="sandbox",let id=args["product_id"] as? String,
              let binding=args["account_binding"] as? String,let token=UUID(uuidString:binding) else {throw BillingError.invalid}
        // Never launch against a currently active store subscription.
        for await value in StoreKit.Transaction.currentEntitlements {
          switch value {
          case .verified(let tx): if tx.productType == .autoRenewable {throw BillingError.invalid}
          case .unverified: throw BillingError.invalid
          }
        }
        guard let product=try await Product.products(for:[id]).first,monthly(product) else {throw BillingError.invalid}
        switch try await product.purchase(options:[.appAccountToken(token)]) {
        case .success(let verification):
          guard case .verified(let tx)=verification,tx.appAccountToken==token else {throw BillingError.invalid}
          guard tx.environment == .sandbox else {throw BillingError.invalid}
          result("purchased")
        case .pending: result("pending")
        case .userCancelled: result("cancelled")
        @unknown default: throw BillingError.invalid
        }
      case "recover":
        if args["restore"] as? Bool==true {try await AppStore.sync()}
        var rows:[[String:Any]]=[]
        verifiedForFinish.removeAll()
        var seen=Set<UInt64>()
        for await item in StoreKit.Transaction.unfinished {
          if let row=record(item,&seen){rows.append(row)}
          if rows.count>64{throw BillingError.invalid}
        }
        for await item in StoreKit.Transaction.currentEntitlements {
          if let row=record(item,&seen){rows.append(row)}
          if rows.count>64{throw BillingError.invalid}
        }
        result(rows)
      case "finish":
        guard let proof=args["proof"] as? String else {throw BillingError.invalid}
        guard let tx=verifiedForFinish.removeValue(forKey:proof) else {throw BillingError.invalid}
        if #available(iOS 16.0, *),tx.environment == .sandbox {await tx.finish()}
        else {throw BillingError.invalid}
        result(nil)
      case "manage":
        guard let scene=UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene}).first(where:{$0.activationState == .foregroundActive}) else {throw BillingError.invalid}
        try await AppStore.showManageSubscriptions(in:scene);result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }catch{result(FlutterError(code:"unavailable",message:"Store operation unavailable; restore purchases to retry",details:nil))}
  }
  deinit {updatesTask?.cancel()}
  private enum BillingError:Error{case invalid}
  private func monthly(_ product:Product)->Bool{
    guard product.type == .autoRenewable,let period=product.subscription?.subscriptionPeriod else{return false}
    return period.unit == .month && period.value==1
  }
  private func record(_ value:VerificationResult<StoreKit.Transaction>,_ seen:inout Set<UInt64>)->[String:Any]?{
    guard case .verified(let tx)=value,tx.productType == .autoRenewable,let binding=tx.appAccountToken else{return nil}
    guard #available(iOS 16.0, *),tx.environment == .sandbox else{return nil}
    guard seen.insert(tx.id).inserted else{return nil}
    verifiedForFinish[value.jwsRepresentation]=tx
    return ["proof":value.jwsRepresentation,"product_id":tx.productID,"binding":binding.uuidString.lowercased(),"state":"purchased"]
  }
}
