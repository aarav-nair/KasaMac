//
//  KasaPlug.swift
//  KasaMac
//

import Foundation

struct KasaPlug: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var name: String
    let address: String
    let model: String?
    var isOn: Bool
    let childIndex: Int?
    let authError: Bool
    let error: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case address
        case model
        case isOn = "is_on"
        case childIndex = "child_index"
        case authError = "auth_error"
        case error
    }

    init(
        id: String,
        name: String,
        address: String,
        model: String? = nil,
        isOn: Bool,
        childIndex: Int? = nil,
        authError: Bool = false,
        error: String? = nil
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.model = model
        self.isOn = isOn
        self.childIndex = childIndex
        self.authError = authError
        self.error = error
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.address = try container.decode(String.self, forKey: .address)
        self.model = try container.decodeIfPresent(String.self, forKey: .model)
        self.isOn = try container.decodeIfPresent(Bool.self, forKey: .isOn) ?? false
        self.childIndex = try container.decodeIfPresent(Int.self, forKey: .childIndex)
        self.authError = try container.decodeIfPresent(Bool.self, forKey: .authError) ?? false
        self.error = try container.decodeIfPresent(String.self, forKey: .error)
    }

    var subtitle: String {
        if let model, !model.isEmpty {
            return "\(model) · \(address)"
        }
        return address
    }
}
