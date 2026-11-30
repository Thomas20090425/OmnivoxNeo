import Foundation
import UIKit
import PencilKit
import SwiftUI
enum NeoNotesInkChecks {
 @MainActor static func run() async throws -> String {

  func stroke(_ points: [CGPoint]) -> PKStroke {
   let path = PKStrokePath(controlPoints: points.enumerated().map { i,p in
    PKStrokePoint(location:p,timeOffset:Double(i)*0.02,size:CGSize(width:3,height:3),opacity:1,force:1,azimuth:0,altitude:.pi/2)
   },creationDate:Date())
   return PKStroke(ink:PKInk(.pen,color:.black),path:path)
  }
  let paths:[[CGPoint]] = [
   [.init(x:100,y:100),.init(x:100,y:140)],
   [.init(x:120,y:120),.init(x:148,y:120)],
   [.init(x:134,y:106),.init(x:134,y:134)],
   [.init(x:168,y:100),.init(x:168,y:140)],
   [.init(x:188,y:113),.init(x:216,y:113)],
   [.init(x:188,y:127),.init(x:216,y:127)]
  ]
  var checks = 0
  let zero = (0...32).map { index -> CGPoint in
   let angle = Double(index) / 32 * 2 * Double.pi
   return CGPoint(x:100 + cos(angle)*12,y:120 + sin(angle)*20)
  }
  let cases: [([[CGPoint]],String,Double)] = [
   (paths,"1+1 =",2),
   (paths.enumerated().filter { $0.offset != 2 }.map(\.element),"1-1 =",0),
   ([zero] + Array(paths.dropFirst()),"0+1 =",1),
   (paths + [[.init(x:210,y:-100),.init(x:80,y:90),.init(x:210,y:300),.init(x:90,y:550)]],"1+1 =",2),
   (Array(paths.dropLast(2)) + [[.init(x:190,y:112),.init(x:203,y:114)],[.init(x:188,y:127),.init(x:213,y:131)]],"1+1 =",2)
  ]
  for (input, expected, value) in cases {
   for (scale, dx, dy) in [(1.0,0.0,0.0),(0.05,-20000.0,10000.0),(20.0,1000000.0,-1000000.0)] {
    let base=PKDrawing(strokes:input.map(stroke))
    let drawing=base.transformed(using:CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:dx,ty:dy))
    let result=try await NNRecognitionService().recognizeLines(drawing.strokes,preferredLanguages:["en-US"],onlyCalculations:true)
    guard let line=result.first, line.text == expected, try NNMathEngine.evaluate(line.text) == value else {
     return "FAIL expected \(expected) scale \(scale): \(result.map(\.text))"
    }
    checks += 1
   }
  }
  let unfinished = try await NNRecognitionService().recognizeLines(Array(paths.dropLast(2)).map(stroke),preferredLanguages:["en-US"],onlyCalculations:true)
  guard unfinished.isEmpty else { return "FAIL: calculating before equals was completed" }
  let unsupported=stroke([.init(x:0,y:0),.init(x:20,y:0),.init(x:0,y:30),.init(x:20,y:30)])
  guard NNInkArithmetic.expression(from:[unsupported]) == nil else { return "FAIL: guessing an unsupported glyph" }
  guard try NNMathEngine.evaluate(NNMathOCRSource.normalized("12x3 =")) == 36,
        try NNMathEngine.evaluate(NNMathOCRSource.normalized("12 X 3 =")) == 36,
        NNMathOCRSource.normalized("x3 = 5") == "x3 = 5" else { return "FAIL: OCR multiplication normalization" }
  checks += 3
  if let url = Bundle.main.url(forResource:"actual-ink",withExtension:"json") {
   let ink = try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as! [String:Any]
   let camera = ink["viewport"] as! [String:Double]
   let scale = camera["scale"] ?? 1
   var actual:[PKStroke] = []
   for record in ink["records"] as! [[String:Any]] {
    let data = Data(base64Encoded:record["data"] as! String)!
    let local = try PKDrawing(data:data)
    let factor = (record["worldPerPoint"] as! Double) * scale
    let x = ((record["originX"] as! Double) - (camera["x"] ?? 0))*scale + 400
    let y = ((record["originY"] as! Double) - (camera["y"] ?? 0))*scale + 300
    actual += local.transformed(using:CGAffineTransform(a:factor,b:0,c:0,d:factor,tx:x,ty:y)).strokes
   }
   let lines = try await NNRecognitionService().recognizeLines(actual,preferredLanguages:["en-US"],onlyCalculations:true)
   let values = lines.compactMap { try? NNMathEngine.evaluate($0.text) }
   guard values.contains(2), values.contains(36) else {
    return "FAIL: actual ink sources \(lines.map { $0.text + " confidence " + String(describing:$0.confidence) }) values \(values)"
   }
   checks += 2
  }
  return "PASS: \(checks + 2) ink recognition/evaluation checks (math, doodles, unequal equals, zoom, offsets and optional actual ink)"

 }
}

@main struct NeoNotesInkProbeApp: App {
 var body: some Scene { WindowGroup { Text("Math Probe").task {
 let output: String
 do { output = try await NeoNotesInkChecks.run() } catch { output = "ERROR: \(error)" }
 try? output.write(to: FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("result.txt"),atomically:true,encoding:.utf8)
 } } }
}
