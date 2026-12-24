import Foundation
import IOKit
import IOUSBHost

private let vendorId = 0x16C0
private let productId = 0x05DC
private let configurationValue = 1
// Интерфейс 1 — прошивальщик, его не трогаем
private let controlInterfaceNumber = 0
private let interfaceWaitAttempts = 60
private let interfaceWaitStep: TimeInterval = 0.05

private let endpointDirectionIn: UInt8 = 0x80
private let endpointTypeMask: UInt8 = 0x03
private let endpointTypeBulk: UInt8 = 0x02

/**
 * Управляющий интерфейс USB-дисплея (VID 0x16C0 / PID 0x05DC) через IOUSBHost — без libusb и драйверов.
 * macOS оставляет vendor-устройство несконфигурированным, поэтому при первом открытии выбираем
 * конфигурацию сами; после этого интерфейсы появляются в IORegistry с небольшой задержкой.
 */
public final class UsbLcdTransport: LcdTransport {
    public let maxPacketSize: Int
    private let device: IOUSBHostDevice
    private let interface: IOUSBHostInterface
    private let outPipe: IOUSBHostPipe
    private let inPipe: IOUSBHostPipe

    /** Первый подходящий дисплей; устройства с тем же USB-ID, которые дисплеем не выглядят, пропускает не трогая. */
    public static func open() throws -> UsbLcdTransport {
        let services = matchingDeviceServices()
        defer { services.forEach { IOObjectRelease($0) } }
        guard !services.isEmpty else { throw LcdError.notFound }
        var lastError: Error = LcdError.notFound
        for service in services {
            do {
                return try open(service)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private static func open(_ deviceService: io_service_t) throws -> UsbLcdTransport {
        let device = try usbCall { try IOUSBHostDevice(__ioService: deviceService, options: [], queue: nil, interestHandler: nil) }
        do {
            // До выбора конфигурации — по дескрипторам, которые устройство отдало при подключении: у дисплея
            // интерфейс 0 с bulk-эндпоинтами. Чужому устройству с тем же общим USB-ID V-USB (USBasp — low-speed,
            // bulk у него не бывает) конфигурацию не меняем и ничего не пишем. Не прочитались дескрипторы — решит
            // рукопожатие: GET_VERSION без service "ui" — тоже не дисплей
            if let configuration = try? device.configurationDescriptor(withConfigurationValue: configurationValue),
               !hasBulkControlInterface(configuration) {
                throw LcdError.foreignDevice
            }
            if device.configurationDescriptor == nil {
                try usbCall { try device.__configure(withValue: configurationValue, matchInterfaces: true) }
            }
            let interfaceService = try waitForInterface(of: deviceService, number: controlInterfaceNumber)
            defer { IOObjectRelease(interfaceService) }
            let interface = try usbCall { try IOUSBHostInterface(__ioService: interfaceService, options: [], queue: nil, interestHandler: nil) }
            do {
                return try UsbLcdTransport(device: device, interface: interface)
            } catch {
                interface.destroy()
                throw error
            }
        } catch {
            device.destroy()
            throw error
        }
    }

    private init(device: IOUSBHostDevice, interface: IOUSBHostInterface) throws {
        let (outAddress, inAddress) = try Self.bulkEndpointAddresses(of: interface)
        self.device = device
        self.interface = interface
        outPipe = try usbCall { try interface.copyPipe(withAddress: Int(outAddress)) }
        inPipe = try usbCall { try interface.copyPipe(withAddress: Int(inAddress)) }
        maxPacketSize = Int(UInt16(littleEndian: inPipe.descriptors.pointee.descriptor.wMaxPacketSize))
    }

    public func write(_ data: Data, timeout: TimeInterval) throws {
        let buffer = NSMutableData(data: data)
        var transferred = 0
        try usbCall { try outPipe.__sendIORequest(with: buffer, bytesTransferred: &transferred, completionTimeout: timeout) }
        guard transferred == data.count else { throw LcdError.usb("отправлено \(transferred) из \(data.count) байт") }
    }

    public func read(maxLength: Int, timeout: TimeInterval) throws -> Data {
        guard let buffer = NSMutableData(length: maxLength) else { throw LcdError.usb("нет памяти под буфер") }
        var transferred = 0
        try usbCall { try inPipe.__sendIORequest(with: buffer, bytesTransferred: &transferred, completionTimeout: timeout) }
        return Data(bytes: buffer.bytes, count: transferred)
    }

    public func close() {
        interface.destroy()
        device.destroy()
    }

    private static func matchingDeviceServices() -> [io_service_t] {
        let matching = IOUSBHostDevice.__createMatchingDictionary(
            withVendorID: NSNumber(value: vendorId),
            productID: NSNumber(value: productId),
            bcdDevice: nil,
            deviceClass: nil,
            deviceSubclass: nil,
            deviceProtocol: nil,
            speed: nil,
            productIDArray: nil
        )
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching.takeRetainedValue(), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var services: [io_service_t] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            services.append(service)
        }
        return services
    }

    private static func hasBulkControlInterface(_ configuration: UnsafePointer<IOUSBConfigurationDescriptor>) -> Bool {
        var current = UnsafeRawPointer(configuration).assumingMemoryBound(to: IOUSBDescriptorHeader.self)
        while let interface = IOUSBGetNextInterfaceDescriptor(configuration, current) {
            if Int(interface.pointee.bInterfaceNumber) == controlInterfaceNumber {
                return (try? bulkEndpointAddresses(configuration: configuration, interface: interface)) != nil
            }
            current = UnsafeRawPointer(interface).assumingMemoryBound(to: IOUSBDescriptorHeader.self)
        }
        return false
    }

    // Матчинг IOUSBHostInterface по VID/PID это устройство не находит, поэтому ищем среди детей устройства
    private static func waitForInterface(of deviceService: io_service_t, number: Int) throws -> io_service_t {
        for _ in 0..<interfaceWaitAttempts {
            if let service = childInterface(of: deviceService, number: number) { return service }
            Thread.sleep(forTimeInterval: interfaceWaitStep)
        }
        throw LcdError.usb("не появился интерфейс \(number)")
    }

    private static func childInterface(of deviceService: io_service_t, number: Int) -> io_service_t? {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(deviceService, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        while case let child = IOIteratorNext(iterator), child != 0 {
            if IOObjectConformsTo(child, "IOUSBHostInterface") != 0,
               let property = IORegistryEntryCreateCFProperty(child, "bInterfaceNumber" as CFString, kCFAllocatorDefault, 0),
               (property.takeRetainedValue() as? Int) == number {
                return child
            }
            IOObjectRelease(child)
        }
        return nil
    }

    private static func bulkEndpointAddresses(of interface: IOUSBHostInterface) throws -> (out: UInt8, in: UInt8) {
        try bulkEndpointAddresses(configuration: interface.configurationDescriptor, interface: interface.interfaceDescriptor)
    }

    private static func bulkEndpointAddresses(
        configuration: UnsafePointer<IOUSBConfigurationDescriptor>,
        interface interfaceDescriptor: UnsafePointer<IOUSBInterfaceDescriptor>
    ) throws -> (out: UInt8, in: UInt8) {
        var outAddress: UInt8?
        var inAddress: UInt8?
        var current = UnsafeRawPointer(interfaceDescriptor).assumingMemoryBound(to: IOUSBDescriptorHeader.self)

        while let endpoint = IOUSBGetNextEndpointDescriptor(configuration, interfaceDescriptor, current) {
            let address = endpoint.pointee.bEndpointAddress
            if endpoint.pointee.bmAttributes & endpointTypeMask == endpointTypeBulk {
                if address & endpointDirectionIn != 0 {
                    inAddress = inAddress ?? address
                } else {
                    outAddress = outAddress ?? address
                }
            }
            current = UnsafeRawPointer(endpoint).assumingMemoryBound(to: IOUSBDescriptorHeader.self)
        }

        guard let outAddress, let inAddress else { throw LcdError.usb("нет bulk-эндпоинтов у интерфейса") }
        return (outAddress, inAddress)
    }
}

/** IOKit кидает NSError с кодом IOReturn — приводим к LcdError с читаемым текстом. */
private func usbCall<T>(_ body: () throws -> T) throws -> T {
    do {
        return try body()
    } catch let error as LcdError {
        throw error
    } catch {
        throw LcdError.usb(error.localizedDescription)
    }
}
