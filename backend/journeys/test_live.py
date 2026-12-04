from datetime import timedelta
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient
from accounts.models import RouteUser
from profiles.models import DriverVehicle, Profile


class TwoPhoneRideTests(TestCase):
    feed_url = "/api/journeys/live/"

    def setUp(self):
        self.driver = self.phone("Armita", driver=True)
        self.passenger = self.phone("Loren")
        self.third = self.phone("Erick")
        self.route = {"origin": "Kalanki", "destination": "PCPS",
                      "departure": (timezone.now()+timedelta(hours=2)).isoformat()}

    def phone(self, name, driver=False):
        user = RouteUser.objects.create(firebase_uid=name)
        Profile.objects.create(user=user, full_name=name, is_driver=driver)
        if driver:
            DriverVehicle.objects.create(user=user, vehicle_type="scooter", capacity=1)
        client = APIClient()
        client.force_authenticate(user)
        return client

    def post(self, client, path, data=None, expected=200):
        response = client.post(path, data or {}, format="json")
        self.assertEqual(response.status_code, expected, response.content)
        return response.json()["data"]

    def feed(self, client):
        return client.get(self.feed_url).json()["data"]["posts"]

    def test_driver_offer_to_real_request_and_shared_chat(self):
        posted = self.post(self.driver, self.feed_url, self.route)
        self.assertEqual(posted, self.post(self.driver, self.feed_url, self.route))
        offer, = self.feed(self.passenger)
        self.assertFalse(offer["mine"])
        self.assertEqual(offer["host"], "Armita")
        self.assertIsNone(offer["room"])
        req = self.post(self.passenger, "/api/ride-requests/",
                        {"journey": offer["offer"], "contribution": "25.50"}, 201)
        self.assertEqual(self.feed(self.passenger)[0]["status"], "pending")
        incoming, = self.feed(self.driver)[0]["pending"]
        self.assertEqual(incoming["name"], "Loren")
        self.assertEqual(float(incoming["fare"]), 25.50)
        path = f"/api/ride-requests/{req['id']}/accept/"
        self.assertEqual(self.third.post(path).status_code, 403)
        self.post(self.driver, path)
        driver, = self.feed(self.driver)
        passenger, = self.feed(self.passenger)
        self.assertTrue(driver["room"])
        self.assertEqual(driver["room"], passenger["room"])
        self.assertEqual(passenger["status"], "accepted")
        self.assertEqual(driver["members"], ["Loren"])
        self.assertEqual(driver["seats"], 0)
        self.assertEqual(self.feed(self.third), [])
        self.assertEqual(self.driver.post(path).status_code, 400)

    def test_driver_takes_passengers_published_free_request(self):
        post = self.post(self.driver, self.feed_url, self.route)
        free = self.post(self.passenger, self.feed_url, self.route)
        path = f"{self.feed_url}{free['id']}/take/"
        self.post(self.driver, path, {"post": post["id"]})
        driver, = self.feed(self.driver)
        passenger, = self.feed(self.passenger)
        self.assertEqual(driver["room"], passenger["room"])
        self.assertTrue(driver["room"])
        self.assertEqual(passenger["members"], ["Loren"])

    def test_driver_cannot_take_different_pickup(self):
        offer = self.post(self.driver, self.feed_url, self.route)
        free = self.post(self.passenger, self.feed_url, dict(self.route, origin="Bhaktapur"))
        res = self.driver.post(f"{self.feed_url}{free['id']}/take/", {"post":offer["id"]})
        self.assertEqual(res.status_code, 400)

    def test_car_passengers_share_driver_room_and_rejection_stays_private(self):
        DriverVehicle.objects.update(vehicle_type="car", capacity=3)
        self.post(self.driver, self.feed_url, self.route)
        ride = self.feed(self.driver)[0]["offer"]
        for client in [self.passenger, self.third]:
            req = self.post(client, "/api/ride-requests/", {"journey":ride}, 201)
            self.post(self.driver, f"/api/ride-requests/{req['id']}/accept/")
        other = self.phone("Other")
        req = self.post(other, "/api/ride-requests/", {"journey":ride}, 201)
        self.post(self.driver, f"/api/ride-requests/{req['id']}/reject/")
        rows = [self.feed(client)[0] for client in (self.driver,self.passenger,self.third)]
        self.assertEqual(len({r["room"] for r in rows}),1)
        self.assertTrue(rows[0]["room"])
        self.assertEqual(set(rows[1]["members"]), {"Loren","Erick"})
        self.assertEqual(rows[0]["seats"],1)
        rejected, = self.feed(other)
        self.assertIsNone(rejected["room"])
        self.assertEqual(rejected["members"],[])
